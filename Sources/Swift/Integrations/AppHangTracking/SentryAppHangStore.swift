import Foundation

/// Owns the mapped episode lifecycle and its handoff to the normal envelope transport.
final class SentryAppHangStore {
    typealias Diagnostic = SentryAppHangFlameGraph.Payload
    static let capacities = SentryHangPersistence.Capacities(images: 20_000, frames: 20_000, nodes: 20_000, stringBytes: 4 * 1_024 * 1_024)

    private struct State {
        var current: SentryAppHangRecord?
        var hasWrittenContext = false
        var liveCollections: Set<SentryHangPersistence.ID> = []
        var previousFatal: SentryAppHangRecord?
        var previousCrashCandidate: SentryAppHangRecord?
        var processedPreviousRun = false
        var memoryReports: [UUID: (record: SentryAppHangRecord, graph: Diagnostic)] = [:]
    }

    private static let maximumPendingReports = 5
    private let fileManager: SentryFileManager
    private let runId: SentryCurrentRun.ID
    private let state = SentryMutex(State())
    let collections: SentryDefaultHangCollectionStore

    init(fileManager: SentryFileManager, runId: SentryCurrentRun.ID) {
        self.fileManager = fileManager
        self.runId = runId
        collections = SentryDefaultHangCollectionStore(fileManager: fileManager)
    }

    func startCollection(id: SentryHangPersistence.ID, createdAt: Date) throws -> SentryMmapHangPersistence {
        state.withLock { _ = $0.liveCollections.insert(id) }
        do {
            return try SentryMmapHangPersistence(id: id, createdAt: createdAt, capacities: Self.capacities, store: collections, tracksEpisode: true)
        } catch {
            state.withLock { _ = $0.liveCollections.remove(id) }
            throw error
        }
    }

    func discardCollection(id: SentryHangPersistence.ID) {
        state.withLock { state in
            collections.removeDirectory(for: id)
            state.liveCollections.remove(id)
        }
    }

    func readCollection(id: SentryHangPersistence.ID) throws -> SentryMmapHangPersistence.ReadView {
        try SentryMmapHangPersistence.openReadView(id: id, maximumCapacities: Self.capacities, store: collections)
    }

    func readEpisode(id: SentryHangPersistence.ID) throws -> SentryAppHangRecord? {
        guard let directory = collections.existingDirectory(for: id),
              let data = try? fileManager.readData(fromPath: directory.appendingPathComponent("context.plist").path) else { return nil }
        let context = try PropertyListDecoder().decode(SentryAppHangRecord.Context.self, from: data)
        return try SentryMappedHangEpisode.read(in: directory, id: id, context: context)
    }

    /// Run once at startup, on the owner's queue before any collections can be created.
    func pruneCollections(now: Date) {
        let cutoff = now.addingTimeInterval(-30 * 24 * 60 * 60)
        for id in collections.listCollectionIDs() {
            guard !state.withLock({ $0.liveCollections.contains(id) }),
                  let directory = collections.existingDirectory(for: id) else { continue }
            do {
                let metadata = try SentryMmapHangPersistence.Files.readMetadata(in: directory, id: id)
                let createdAt = Date(timeIntervalSince1970: Double(bitPattern: metadata.word(at: SentryMmapHangPersistence.Metadata.Offset.createdAt)))
                if createdAt < cutoff { collections.removeDirectory(for: id) }
            } catch SentryHangMappedStorageError.unsupportedVersion {
                // A different SDK release may still be able to read this collection.
            } catch {
                SentrySDKLog.warning("Removing unreadable mapped app hang \(id): \(error)")
                collections.removeDirectory(for: id)
            }
        }
    }

    /// Called in observation order. Publish recovery before building the attachment.
    func record(_ episode: SentryAppHangEpisode, observedAt: Date, startedAt: Date, timing: SentryAppHangRecord.Timing,
                mapped: SentryMappedHangEpisode?, context: () -> SentryAppHangRecord.Context) -> SentryAppHangRecord? {
        guard episode.isReportingEligible else { return nil }
        let existingContext = state.withLock { $0.current?.id == episode.id ? $0.current?.context : nil }
        let episodeContext = existingContext ?? context()
        return state.withLock { state in
            let outcome = SentryAppHangRecord.State(episode.outcome)
            let record: SentryAppHangRecord
            if var current = state.current, current.id == episode.id {
                guard current.state != .recovered, current.state != .interrupted else { return nil }
                current.state = outcome
                current.timing = timing
                current.duration = max(current.duration, episode.duration.timeInterval)
                current.updatedAt = max(current.updatedAt, observedAt)
                record = current
            } else {
                state.hasWrittenContext = false
                record = .init(id: episode.id, runId: runId, startedAt: startedAt, updatedAt: observedAt,
                               duration: episode.duration.timeInterval, state: outcome, context: episodeContext, timing: timing)
            }
            if let mapped {
                if !state.hasWrittenContext {
                    state.hasWrittenContext = write(episodeContext, named: "context.plist", id: episode.id)
                }
                if state.hasWrittenContext { mapped.publish(record) }
            }
            state.current = record
            return record
        }
    }

    func stageRecovery(_ record: SentryAppHangRecord, mapped: Bool, memoryDiagnostic: Diagnostic?) {
        state.withLock { state in
            if mapped {
                _ = stage(record)
                state.liveCollections.remove(.init(rawValue: record.id))
            } else if let memoryDiagnostic {
                state.memoryReports[record.id] = (record, memoryDiagnostic)
                if state.memoryReports.count > Self.maximumPendingReports,
                   let oldest = state.memoryReports.values.filter({ $0.record.id != record.id }).min(by: { $0.record.updatedAt < $1.record.updatedAt }) {
                    state.memoryReports.removeValue(forKey: oldest.record.id)
                }
            }
            state.current = nil
        }
    }

    var previousFatalHang: SentryAppHangRecord? {
        state.withLock { $0.previousFatal }
    }

    /// Only startup infers an unobserved termination. A recorded crash requires the report's timestamp.
    @discardableResult
    func classifyPreviousRun(currentAppState: SentryAppState, crashedLastLaunch: Bool?) -> SentryAppHangRecord? {
        state.withLock { state in
            guard !state.processedPreviousRun else { return state.previousFatal }
            guard currentAppState.runId == runId else { return nil }
            state.processedPreviousRun = true
            guard var candidate = recoverPreviousEpisodes(current: currentAppState, previous: crashedLastLaunch == nil ? nil : fileManager.readPreviousAppState(),
                                                            excluding: state.liveCollections) else { return nil }
            if crashedLastLaunch == true {
                state.previousCrashCandidate = candidate
            } else {
                candidate.state = .fatal
                if stage(candidate) { state.previousFatal = candidate }
            }
            return state.previousFatal
        }
    }

    private func recoverPreviousEpisodes(current: SentryAppState, previous: SentryAppState?,
                                         excluding live: Set<SentryHangPersistence.ID>) -> SentryAppHangRecord? {
        var candidate: SentryAppHangRecord?
        for id in collections.listCollectionIDs() where !live.contains(id) && readPending(id: id.rawValue) == nil {
            guard let record = recoverEpisode(id: id) else { continue }
            if record.runId == runId { continue }
            if record.state == .recovered {
                _ = stage(record)
            } else if let previous, record.isFatal(previous: previous, current: current), candidate.map({ $0.updatedAt < record.updatedAt }) != false {
                if let candidate { collections.removeDirectory(for: .init(rawValue: candidate.id)) }
                candidate = record
            } else {
                collections.removeDirectory(for: id)
            }
        }
        return candidate
    }

    private func recoverEpisode(id: SentryHangPersistence.ID) -> SentryAppHangRecord? {
        do {
            if let record = try readEpisode(id: id) { return record }
        } catch SentryHangMappedStorageError.unsupportedVersion {
            return nil
        } catch {
            SentrySDKLog.warning("Removing unreadable mapped app hang episode \(id): \(error)")
        }
        collections.removeDirectory(for: id)
        return nil
    }

    /// A native crash is authoritative for the session, but it does not swallow an overlapping hang.
    func classifyCrash(runId: SentryCurrentRun.ID, timestamp: Date) {
        state.withLock { state in
            guard var record = state.previousCrashCandidate, record.runId == runId else { return }
            // Native crash reports have Unix-second timestamps. Allow their rounding and the
            // one-second interval between ongoing hang observations, not the whole app run.
            let delta = timestamp.timeIntervalSince(record.updatedAt)
            guard (-1...1).contains(delta) else { return }
            record.state = .fatal
            if stage(record) { state.previousCrashCandidate = nil }
        }
    }

    func writeSession(_ session: SentrySession, for record: SentryAppHangRecord) -> Bool {
        state.withLock { _ in
            guard readPending(id: record.id) != nil,
                  let path = path("session.json", for: record.id),
                  let data = SentrySerializationSwift.data(withJSONObject: session.serializeForPersistence()) else { return false }
            return fileManager.write(data, toPath: path)
        }
    }

    func pendingReports() -> [SentryAppHangRecord] {
        state.withLock { state in
            (loadPendingReports() + state.memoryReports.values.map(\.record)).sorted { $0.updatedAt < $1.updatedAt }
        }
    }

    func readDiagnostic(for record: SentryAppHangRecord) -> Data? {
        let graph: Diagnostic?
        if let memory = state.withLock({ $0.memoryReports[record.id]?.graph }) {
            graph = memory
        } else {
            do {
                let view = try readCollection(id: .init(rawValue: record.id))
                let inApp = record.context.inAppIncludes.map { SentryInAppLogic(inAppIncludes: $0) }
                graph = try SentryAppHangFlameGraph.makePayload(from: view) { inApp?.is(inApp: $0.path) }
            } catch {
                SentrySDKLog.warning("Unable to reconstruct mapped app hang \(record.id): \(error)")
                return nil
            }
        }
        guard let graph, let data = try? JSONEncoder().encode(graph), data.count <= Diagnostic.maximumAttachmentBytes else { return nil }
        return data
    }

    func readSession(for record: SentryAppHangRecord) -> SentrySession? {
        guard let path = path("session.json", for: record.id), let data = try? fileManager.readData(fromPath: path) else { return nil }
        return SentrySerializationSwift.session(with: data)
    }

    func complete(_ record: SentryAppHangRecord) {
        state.withLock { state in
            if state.memoryReports.removeValue(forKey: record.id) == nil {
                collections.removeDirectory(for: .init(rawValue: record.id))
            }
        }
    }

    private func stage(_ record: SentryAppHangRecord) -> Bool {
        if readPending(id: record.id) != nil { return true }
        guard write(record, named: "report.plist", id: record.id) else { return false }
        let pending = loadPendingReports()
        for expired in pending.filter({ $0.id != record.id }).prefix(max(0, pending.count - Self.maximumPendingReports)) {
            collections.removeDirectory(for: .init(rawValue: expired.id))
        }
        return true
    }

    private func loadPendingReports() -> [SentryAppHangRecord] {
        collections.listCollectionIDs().compactMap { readPending(id: $0.rawValue) }.sorted { $0.updatedAt < $1.updatedAt }
    }

    private func readPending(id: UUID) -> SentryAppHangRecord? {
        guard let path = path("report.plist", for: id), let data = try? fileManager.readData(fromPath: path),
              let record = try? PropertyListDecoder().decode(SentryAppHangRecord.self, from: data), record.id == id,
              record.state == .fatal || record.state == .recovered else { return nil }
        return record
    }

    private func write(_ value: some Encodable, named name: String, id: UUID) -> Bool {
        guard let path = path(name, for: id), let data = try? PropertyListEncoder().encode(value) else { return false }
        return fileManager.write(data, toPath: path)
    }

    private func path(_ filename: String, for id: UUID) -> String? {
        collections.existingDirectory(for: .init(rawValue: id))?.appendingPathComponent(filename).path
    }
}
