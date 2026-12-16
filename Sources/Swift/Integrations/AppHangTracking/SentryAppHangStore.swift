import Foundation

/// Keeps the active episode separate from reports ready for handoff. A report remains on disk
/// until it is filtered or the event transport confirms that it has cached the envelope.
final class SentryAppHangStore {
    typealias Diagnostic = SentryAppHangFlameGraph.Payload
    static let capacities = SentryHangPersistence.Capacities(images: 20_000, frames: 20_000, nodes: 20_000, stringBytes: 4 * 1_024 * 1_024)

    private struct State {
        var current: SentryAppHangRecord?
        var previousFatal: SentryAppHangRecord?
        var processedPreviousRun = false
        // Fallback collections can only be reported while this process is alive.
        var memoryReports: [UUID: (record: SentryAppHangRecord, graph: Diagnostic)] = [:]
    }

    private static let maximumPendingReports = 5
    private static let episodePrefix = "app-hang-v3-"
    private let fileManager: SentryFileManager
    private let runId: SentryCurrentRun.ID
    private let state = SentryMutex(State())
    let recordPath: String
    let collections: SentryDefaultHangCollectionStore
    private let directory: URL

    init(fileManager: SentryFileManager, runId: SentryCurrentRun.ID) {
        self.fileManager = fileManager
        self.runId = runId
        directory = fileManager.getSentryPathAsURL()
        recordPath = directory.appendingPathComponent("app-hang-v3.plist").path
        collections = SentryDefaultHangCollectionStore(fileManager: fileManager)
    }

    func readCollection(id: SentryHangPersistence.ID) throws -> SentryMmapHangPersistence.ReadView {
        try SentryMmapHangPersistence.openReadView(id: id, maximumCapacities: Self.capacities, store: collections)
    }

    /// Run once at startup, on the owner's queue before any collections can be created.
    func pruneCollections(now: Date) {
        let cutoff = now.addingTimeInterval(-30 * 24 * 60 * 60)
        for id in collections.listCollectionIDs() {
            guard let directory = collections.existingDirectory(for: id) else { continue }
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

    /// Records recovery or interruption before handing the result off to any consumer.
    func record(_ episode: SentryAppHangEpisode, observedAt: Date, context: () -> SentryAppHangRecord.Context) -> SentryAppHangRecord? {
        guard episode.isReportingEligible else { return nil }
        // Scope serialization can acquire other locks. Never invoke it under the store mutex.
        let existingContext = state.withLock { $0.current?.id == episode.id ? $0.current?.context : nil }
        let episodeContext = existingContext ?? context()
        return state.withLock { state in
            let outcome: SentryAppHangRecord.State
            switch episode.outcome {
            case .ongoing: outcome = .unresolved
            case .recovered: outcome = .recovered
            case .interrupted: outcome = .interrupted
            }
            var record: SentryAppHangRecord
            if let current = state.current, current.id == episode.id {
                guard current.state == .unresolved else { return nil }
                record = current
                record.duration = max(current.duration, episode.duration.timeInterval)
                record.updatedAt = max(current.updatedAt, observedAt)
                record.state = outcome
            } else {
                // A late terminal callback from an older subscription cannot resolve a newer hang.
                guard outcome == .unresolved || state.current?.state != .unresolved else { return nil }
                if let current = state.current, readPending(id: current.id) == nil {
                    removeEpisode(current.id)
                }
                record = SentryAppHangRecord(episode: episode, runId: runId, observedAt: observedAt, state: outcome, context: episodeContext)
            }
            guard write(record, to: recordPath) else {
                if outcome != .unresolved {
                    state.current = nil
                    // If the terminal state can't be written, the old unresolved record is no longer evidence.
                    fileManager.removeFile(atPath: recordPath)
                    removeEpisode(episode.id)
                }
                return nil
            }
            state.current = record
            return record
        }
    }

    /// Sample records go directly to mmap. Only timing evidence needs a periodic update.
    func updateObservation(of episode: SentryAppHangEpisode, firstObservedAt: Date,
                           observedAt: Date, context: () -> SentryAppHangRecord.Context) {
        // Retry a failed initial write without shifting the original hang start time.
        if !state.withLock({ $0.current?.id == episode.id }) {
            guard record(episode, observedAt: firstObservedAt, context: context) != nil else { return }
        }
        state.withLock { state in
            guard var current = state.current, current.id == episode.id,
                  current.state == .unresolved, observedAt > current.updatedAt else { return }
            current.updatedAt = observedAt
            current.duration = max(current.duration, observedAt.timeIntervalSince(current.startedAt))
            if write(current, to: recordPath) { state.current = current }
        }
    }

    func stageRecovery(episodeID: UUID, memoryDiagnostic: Diagnostic? = nil) {
        state.withLock { state in
            guard let current = state.current, current.id == episodeID, current.state == .recovered else { return }
            if let memoryDiagnostic {
                state.memoryReports[episodeID] = (current, memoryDiagnostic)
                if state.memoryReports.count > Self.maximumPendingReports,
                   let oldest = state.memoryReports.values.filter({ $0.record.id != episodeID }).min(by: { $0.record.updatedAt < $1.record.updatedAt }) {
                    state.memoryReports.removeValue(forKey: oldest.record.id)
                }
            } else {
                guard stage(current) else { return }
            }
            fileManager.removeFile(atPath: recordPath)
        }
    }

    var previousFatalHang: SentryAppHangRecord? {
        state.withLock { $0.previousFatal }
    }

    /// Only startup classifies evidence. A nil crash result means it was unavailable.
    @discardableResult
    func classifyPreviousRun(currentAppState: SentryAppState, crashedLastLaunch: Bool?) -> SentryAppHangRecord? {
        state.withLock { state in
            guard !state.processedPreviousRun else { return crashedLastLaunch == false ? state.previousFatal : nil }
            guard currentAppState.runId == runId else { return nil }
            state.processedPreviousRun = true
            guard var record = readRecord(at: recordPath), record.runId != runId else { return nil }
            if crashedLastLaunch == false, let previous = fileManager.readPreviousAppState(),
               record.isFatal(previous: previous, current: currentAppState) {
                record.state = .fatal
                guard stage(record) else { return nil }
                state.previousFatal = record
                SentrySDKLog.debug("Inferred a fatal V3 app hang from the previous run's unresolved episode.")
            } else if record.state == .recovered {
                // The app may have exited after saving recovery but before staging the report.
                guard stage(record) else { return nil }
            } else if readPending(id: record.id) == nil {
                removeEpisode(record.id)
            }
            fileManager.removeFile(atPath: recordPath)
            return state.previousFatal
        }
    }

    func writeSession(_ session: SentrySession, for record: SentryAppHangRecord) -> Bool {
        state.withLock { _ in
            guard readPending(id: record.id) != nil,
                  let data = SentrySerializationSwift.data(withJSONObject: session.serializeForPersistence()) else { return false }
            return fileManager.write(data, toPath: path("session.json", for: record.id))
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
        guard let data = try? fileManager.readData(fromPath: path("session.json", for: record.id)) else { return nil }
        return SentrySerializationSwift.session(with: data)
    }

    func complete(_ record: SentryAppHangRecord) {
        state.withLock { state in
            if state.memoryReports.removeValue(forKey: record.id) == nil {
                removePendingReport(record.id)
            }
        }
    }

    private func stage(_ record: SentryAppHangRecord) -> Bool {
        if readPending(id: record.id) != nil { return true }
        guard createEpisodeDirectory(record.id), write(record, to: path("report.plist", for: record.id)) else { return false }
        let pending = loadPendingReports()
        for expired in pending.filter({ $0.id != record.id }).prefix(max(0, pending.count - Self.maximumPendingReports)) {
            removePendingReport(expired.id)
        }
        return true
    }

    private func loadPendingReports() -> [SentryAppHangRecord] {
        fileManager.allFilesInFolder(directory.path).compactMap { name in
            guard name.hasPrefix(Self.episodePrefix), let id = UUID(uuidString: String(name.dropFirst(Self.episodePrefix.count))) else { return nil }
            return readPending(id: id)
        }.sorted { $0.updatedAt < $1.updatedAt }
    }

    private func readPending(id: UUID) -> SentryAppHangRecord? {
        guard let record = readRecord(at: path("report.plist", for: id)), record.id == id,
              record.state == .fatal || record.state == .recovered else { return nil }
        return record
    }

    private func readRecord(at path: String) -> SentryAppHangRecord? {
        guard let data = try? fileManager.readData(fromPath: path) else { return nil }
        return try? PropertyListDecoder().decode(SentryAppHangRecord.self, from: data)
    }

    private func write(_ record: SentryAppHangRecord, to path: String) -> Bool {
        guard let data = try? PropertyListEncoder().encode(record) else { return false }
        return fileManager.write(data, toPath: path)
    }

    private func episodeDirectory(_ id: UUID) -> URL {
        directory.appendingPathComponent(Self.episodePrefix + id.uuidString, isDirectory: true)
    }

    private func path(_ filename: String, for id: UUID) -> String {
        episodeDirectory(id).appendingPathComponent(filename).path
    }

    private func createEpisodeDirectory(_ id: UUID) -> Bool {
        let path = episodeDirectory(id).path
        if fileManager.isDirectory(path) { return true }
        do {
            try SentryFileManager.createDirectory(atPath: path)
            return true
        } catch {
            SentrySDKLog.warning("Could not create the V3 hang diagnostic directory: \(error)")
            return false
        }
    }

    private func removePendingReport(_ id: UUID) {
        removeEpisode(id)
        collections.removeDirectory(for: .init(rawValue: id))
    }

    private func removeEpisode(_ id: UUID) {
        fileManager.removeFile(atPath: episodeDirectory(id).path)
    }
}
