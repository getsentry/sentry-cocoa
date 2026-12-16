import Foundation

/// Stores evidence for the current reportable episode independently of its stack collection.
/// Startup can classify an episode without opening the mapped sample tables.
final class SentryAppHangStore {
    static let capacities = SentryHangPersistence.Capacities(images: 20_000, frames: 20_000, nodes: 20_000, stringBytes: 4 * 1_024 * 1_024)

    private struct State {
        var current: SentryAppHangRecord?
        var previousFatal: SentryAppHangRecord?
        var processedPreviousRun = false
    }

    private let fileManager: SentryFileManager
    private let runId: SentryCurrentRun.ID
    private let state = SentryMutex(State())
    let recordPath: String
    let collections: SentryDefaultHangCollectionStore

    init(fileManager: SentryFileManager, runId: SentryCurrentRun.ID) {
        self.fileManager = fileManager
        self.runId = runId
        recordPath = fileManager.getSentryPathAsURL().appendingPathComponent("app-hang-v3.plist").path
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
                record = SentryAppHangRecord(episode: episode, runId: runId, observedAt: observedAt, state: outcome, context: episodeContext)
            }
            guard write(record) else {
                if outcome != .unresolved {
                    state.current = nil
                    // If the terminal state can't be written, the old unresolved record is no longer evidence.
                    fileManager.removeFile(atPath: recordPath)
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
            if write(current) { state.current = current }
        }
    }

    private func write(_ record: SentryAppHangRecord) -> Bool {
        guard let data = try? PropertyListEncoder().encode(record) else { return false }
        return fileManager.write(data, toPath: recordPath)
    }

    var previousFatalHang: SentryAppHangRecord? {
        state.withLock { $0.previousFatal }
    }

    /// Only startup classifies and consumes evidence. A nil crash result means it was unavailable.
    @discardableResult
    func classifyPreviousRun(currentAppState: SentryAppState, crashedLastLaunch: Bool?) -> SentryAppHangRecord? {
        state.withLock { state in
            guard !state.processedPreviousRun else { return crashedLastLaunch == false ? state.previousFatal : nil }
            guard currentAppState.runId == runId else { return nil }
            state.processedPreviousRun = true
            let record = (try? fileManager.readData(fromPath: recordPath)).flatMap {
                try? PropertyListDecoder().decode(SentryAppHangRecord.self, from: $0)
            }
            guard record?.runId != runId else { return nil }
            fileManager.removeFile(atPath: recordPath)
            if let record, crashedLastLaunch == false, let previous = fileManager.readPreviousAppState(),
               record.isFatal(previous: previous, current: currentAppState) {
                state.previousFatal = record
                SentrySDKLog.debug("Inferred a fatal V3 app hang from the previous run's unresolved episode.")
            }
            return state.previousFatal
        }
    }

    func readPreviousDiagnostic(for record: SentryAppHangRecord) -> Data? {
        guard state.withLock({ $0.previousFatal?.id == record.id }) else { return nil }
        do {
            let view = try readCollection(id: .init(rawValue: record.id))
            let inApp = record.context.inAppIncludes.map { SentryInAppLogic(inAppIncludes: $0) }
            let payload = try SentryAppHangFlameGraph.makePayload(from: view) { inApp?.is(inApp: $0.path) }
            guard let graph = payload,
                  let data = try? JSONEncoder().encode(graph),
                  data.count <= SentryAppHangFlameGraph.Payload.maximumAttachmentBytes else { return nil }
            return data
        } catch {
            SentrySDKLog.warning("Unable to reconstruct mapped app hang \(record.id): \(error)")
            return nil
        }
    }
}
