import Foundation

/// Owns the mapped episode lifecycle and its handoff to the normal envelope transport.
// swiftlint:disable:next type_body_length
final class SentryAppHangStore {
    typealias Diagnostic = SentryAppHangFlameGraph.Payload
    typealias DiagnosticResult = Result<Diagnostic, DiagnosticFailure>

    enum DiagnosticFailure: Error {
        case missingMainThread
        case persistence(Error)
    }

    /// Mapped storage holds the writer during sampling and only the collection ID afterwards.
    private enum Storage<Mapped> {
        case mapped(Mapped)
        case memory(SentryInMemoryHangPersistence)
    }

    private struct Recording {
        let storage: Storage<SentryMmapHangPersistence>
        let crashHandlerEnabled: Bool
        var latest: SentryHangPersistence.Episode?

        var backend: any SentryHangPersistenceBackend {
            switch storage {
            case .mapped(let backend): return backend
            case .memory(let backend): return backend
            }
        }
    }

    private typealias DiagnosticSource = Storage<SentryHangPersistence.ID>

    // The node cap covers the benchmarked sampling workload and stays below the observed
    // jump in heap usage (see PR #9864). Frame and image caps match it to allow one distinct
    // frame per node and one distinct image per frame. The string budget is an arbitrary
    // limit on UTF-8 image paths, not a measured threshold.
    static let capacities = SentryHangPersistence.Capacities(
        images: 20_000,
        frames: 20_000,
        nodes: 20_000,
        stringBytes: 4 * 1_024 * 1_024
    )

    private struct State {
        var recordings: [UUID: Recording] = [:]
        var liveCollections: Set<SentryHangPersistence.ID> = []
        var previousCrashCandidate: SentryHangPersistence.Episode?
        var previousFatal: SentryHangPersistence.Episode?
        var memoryReports: [UUID: (report: SentryAppHangReport, graph: Diagnostic)] = [:]
    }

    private static let maximumPendingReports = 5
    private let fileManager: SentryFileManager
    private let crashReporterState: SentryCrashReporterState
    let runId: SentryCurrentRun.ID
    private let state = SentryMutex(State())
    typealias LiveDiagnostic = (id: UUID, graph: Diagnostic)
    private let capturePending: ((SentryAppHangStore, LiveDiagnostic?) -> Void)?
    private let reportQueue: SentryDispatchQueueWrapper
    let collections: SentryDefaultHangCollectionStore

    init(
        fileManager: SentryFileManager,
        runId: SentryCurrentRun.ID,
        crashReporterState: SentryCrashReporterState,
        reportQueue: SentryDispatchQueueWrapper,
        capturePending: ((SentryAppHangStore, LiveDiagnostic?) -> Void)? = nil
    ) {
        self.capturePending = capturePending
        self.reportQueue = reportQueue
        self.fileManager = fileManager
        self.crashReporterState = crashReporterState
        self.runId = runId
        collections = SentryDefaultHangCollectionStore(fileManager: fileManager)
    }

    // MARK: - Recording

    /// The episode processing queue serializes updates independently of stack unwinding.
    func record(_ update: SentryAppHangObservation.Update, profiling: (startedAt: Date?, endedAt: Date?)) {
        var episode = update.episode
        var recording = state.withLock { $0.recordings[episode.id] } ?? startRecording(episode)
        if update.isReportingEligible {
            if let previous = recording.latest?.episode {
                episode.duration = max(previous.duration, episode.duration)
                episode.observedAt = max(previous.observedAt, episode.observedAt)
            }
            let checkpoint = SentryHangPersistence.Episode(
                episode: episode,
                runId: runId,
                crashHandlerEnabled: recording.crashHandlerEnabled,
                profilingStartedAt: profiling.startedAt,
                profilingEndedAt: profiling.endedAt
            )
            recording.latest = checkpoint
            if case .mapped(let writer) = recording.storage {
                do {
                    try writer.publishEpisode(checkpoint)
                } catch {
                    SentrySDKLog.warning("Unable to persist app hang checkpoint \(episode.id): \(error)")
                }
            }
        }
        state.withLock { $0.recordings[episode.id] = recording }
    }

    private func startRecording(_ episode: SentryAppHangEpisode) -> Recording {
        let id = SentryHangPersistence.ID(rawValue: episode.id)
        let crashHandlerEnabled = crashReporterState.installed
        if let writer = try? startCollection(id: id, createdAt: episode.observedAt) {
            return Recording(storage: .mapped(writer), crashHandlerEnabled: crashHandlerEnabled)
        }
        let memory = SentryInMemoryHangPersistence(capacities: Self.capacities)
        return Recording(storage: .memory(memory), crashHandlerEnabled: crashHandlerEnabled)
    }

    func makeRecorder(for episodeID: UUID) -> SentryHangStackRecorder? {
        let backend = state.withLock { $0.recordings[episodeID]?.backend }
        return backend.map { SentryHangStackRecorder(backend: $0) }
    }

    /// The sampling queue has drained. Release the mapped writer before opening a read view.
    private func detachRecording(for episodeID: UUID) -> (DiagnosticSource, SentryHangPersistence.Episode?)? {
        guard let recording = state.withLock({ $0.recordings.removeValue(forKey: episodeID) }) else { return nil }
        switch recording.storage {
        case .mapped: return (.mapped(.init(rawValue: episodeID)), recording.latest)
        case .memory(let memory): return (.memory(memory), recording.latest)
        }
    }

    func finishRecording(for episodeID: UUID, completion: @escaping (DiagnosticResult) -> Void) {
        guard let (source, latest) = detachRecording(for: episodeID) else { return }
        reportQueue.dispatchAsync { [self] in
            // Only reportable hangs have a checkpoint.
            guard let latest else {
                if case .mapped(let id) = source { discardCollection(id: id) }
                return
            }
            let result = makeDiagnostic(from: source)
            switch source {
            case .mapped(let id):
                if latest.episode.outcome == .recovered {
                    state.withLock { _ = $0.liveCollections.remove(id) }
                    trimPendingReports(loadPendingReports())
                } else {
                    discardCollection(id: id)
                }
            case .memory:
                if latest.episode.outcome == .recovered, case .success(let graph) = result {
                    stageMemoryReport(SentryAppHangReport(episode: latest, isFatal: false), graph: graph)
                }
            }
            completion(result)
            if latest.episode.outcome == .recovered {
                capturePending?(self, (try? result.get()).map { (episodeID, $0) })
            }
        }
    }

    private func makeDiagnostic(from source: DiagnosticSource) -> DiagnosticResult {
        do {
            let payload: Diagnostic?
            switch source {
            case .mapped(let id):
                payload = try readMappedDiagnostic(id: id)
            case .memory(let backend):
                payload = SentryAppHangFlameGraph.makePayload(
                    images: backend.images, frames: backend.frames, nodes: backend.nodes,
                    attributedThreadID: SentryAppHangFlameGraph.mainThreadID
                )
            }
            return payload.map { .success($0) } ?? .failure(.missingMainThread)
        } catch {
            return .failure(.persistence(error))
        }
    }

    // MARK: - Collections

    func startCollection(id: SentryHangPersistence.ID, createdAt: Date) throws -> SentryMmapHangPersistence {
        state.withLock { _ = $0.liveCollections.insert(id) }
        do {
            return try SentryMmapHangPersistence(
                id: id, createdAt: createdAt, sdkVersion: SentryMeta.versionString, capacities: Self.capacities, store: collections
            )
        } catch {
            state.withLock { _ = $0.liveCollections.remove(id) }
            throw error
        }
    }

    func discardCollection(id: SentryHangPersistence.ID) {
        collections.removeDirectory(for: id)
        state.withLock { _ = $0.liveCollections.remove(id) }
    }

    func readCollection(id: SentryHangPersistence.ID) throws -> SentryMmapHangPersistence.ReadView {
        try SentryMmapHangPersistence.openReadView(id: id, maximumCapacities: Self.capacities, store: collections)
    }

    func readEpisode(id: SentryHangPersistence.ID) throws -> SentryHangPersistence.Episode? {
        guard let directory = collections.existingDirectory(for: id) else { return nil }
        do {
            return try SentryMmapHangPersistence.Episode.Reader().read(from: directory, id: id)
        } catch let error as POSIXError where error.code == .ENOENT {
            return nil
        }
    }

    /// Return the surviving collections for restoration, skipping any still being recorded.
    @discardableResult
    func pruneCollections(now: Date) -> [SentryHangPersistence.ID] {
        let cutoff = now.addingTimeInterval(-30 * 24 * 60 * 60)
        return collections.listCollectionIDs().filter { id in
            guard !state.withLock({ $0.liveCollections.contains(id) }),
                  let directory = collections.existingDirectory(for: id) else { return false }
            do {
                let metadata = try SentryMmapHangPersistence.Metadata.Reader().read(from: directory, id: id)
                if metadata.createdAt >= cutoff { return true }
            } catch SentryHangMappedStorageError.unsupportedVersion {
                // A different SDK release may still be able to read this collection.
                return false
            } catch {
                SentrySDKLog.warning("Removing unreadable mapped app hang \(id): \(error)")
            }
            collections.removeDirectory(for: id)
            return false
        }
    }

    private func stageMemoryReport(_ report: SentryAppHangReport, graph: Diagnostic) {
        state.withLock { state in
            state.memoryReports[report.id] = (report, graph)
            if state.memoryReports.count > Self.maximumPendingReports,
               let oldest = state.memoryReports.values.filter({ $0.report.id != report.id }).min(by: { $0.report.observedAt < $1.report.observedAt }) {
                state.memoryReports.removeValue(forKey: oldest.report.id)
            }
        }
    }

    // MARK: - Previous run

    var previousFatalHang: SentryHangPersistence.Episode? {
        state.withLock { $0.previousFatal }
    }

    // Session finalization and watchdog detection need the decision before report restoration.
    @discardableResult
    func classifyPreviousRun(currentAppState: SentryAppState, crashedLastLaunch: Bool) -> SentryHangPersistence.Episode? {
        guard currentAppState.runId == runId,
              let previous = fileManager.readPreviousAppState(), previous.runId != nil else { return nil }
        if let previousFatalHang { return previousFatalHang }
        var candidate: SentryHangPersistence.Episode?
        for id in collections.listCollectionIDs() {
            guard let checkpoint = try? readEpisode(id: id), !checkpoint.isInferredFatal,
                  isFatal(checkpoint, previous: previous, current: currentAppState),
                  candidate.map({ $0.episode.observedAt < checkpoint.episode.observedAt }) != false else { continue }
            candidate = checkpoint
        }
        if crashedLastLaunch {
            state.withLock { $0.previousCrashCandidate = candidate }
            return nil
        }
        state.withLock { $0.previousFatal = candidate }
        return candidate
    }

    /// Crash reports have second precision and ongoing observations are one second apart.
    /// Only the crash ends the session, even when the hang also produces a fatal event.
    func classifyCrash(runId: SentryCurrentRun.ID, timestamp: Date) {
        reportQueue.dispatchAsync { [self] in
            guard let candidate = state.withLock({ $0.previousCrashCandidate }), candidate.runId == runId,
                  abs(timestamp.timeIntervalSince(candidate.episode.observedAt)) <= 1 else { return }
            let id = SentryHangPersistence.ID(rawValue: candidate.episode.id)
            guard restoreReport(id: id, fatal: candidate) != nil else { return }
            state.withLock { $0.previousCrashCandidate = nil }
            capturePending?(self, nil)
        }
    }

    private func isFatal(_ checkpoint: SentryHangPersistence.Episode, previous: SentryAppState, current: SentryAppState) -> Bool {
        let episode = checkpoint.episode
        guard episode.outcome == .ongoing, checkpoint.crashHandlerEnabled,
              previous.runId == checkpoint.runId, checkpoint.runId != current.runId,
              episode.observedAt.timeIntervalSince1970.isFinite, episode.startedAt >= previous.systemBootTimestamp,
              episode.observedAt >= episode.startedAt else { return false }
        return previous.isActive && previous.isSDKRunning && !previous.wasTerminated && !previous.isDebugging
            && previous.vendorId == current.vendorId && previous.osVersion == current.osVersion
            && previous.systemBootTimestamp == current.systemBootTimestamp
            && previous.systemBootTimestamp.timeIntervalSince1970 > 0
    }

    /// Enqueue before the first capture or recording of this launch.
    func restoreReports(now: Date) {
        reportQueue.dispatchAsync { [self] in
            let fatal = previousFatalHang
            let reports = pruneCollections(now: now).compactMap { id in
                restoreReport(id: id, fatal: fatal)
            }
            trimPendingReports(reports)
            capturePending?(self, nil)
        }
    }

    private func restoreReport(id: SentryHangPersistence.ID, fatal: SentryHangPersistence.Episode?) -> SentryAppHangReport? {
        if let fatal, id.rawValue == fatal.episode.id {
            guard let directory = collections.existingDirectory(for: id) else { return nil }
            do {
                try SentryMmapHangPersistence.Episode.markInferredFatal(in: directory, id: id)
            } catch {
                SentrySDKLog.warning("Unable to persist fatal app hang classification for \(id): \(error)")
            }
            return SentryAppHangReport(episode: fatal, isFatal: true)
        }

        do {
            if let checkpoint = try readEpisode(id: id) {
                if checkpoint.isInferredFatal || checkpoint.episode.outcome == .recovered {
                    return SentryAppHangReport(episode: checkpoint, isFatal: checkpoint.isInferredFatal)
                }
                // The native crash source may finish processing after startup restoration.
                if checkpoint.runId == runId || state.withLock({ $0.previousCrashCandidate?.episode.id == id.rawValue }) { return nil }
            }
        } catch SentryHangMappedStorageError.unsupportedVersion {
            return nil
        } catch {
            SentrySDKLog.warning("Removing unreadable mapped app hang episode \(id): \(error)")
        }
        collections.removeDirectory(for: id)
        return nil
    }

    // MARK: - Pending reports

    func pendingReports() -> [SentryAppHangReport] {
        let memory = state.withLock { $0.memoryReports.values.map(\.report) }
        return (loadPendingReports() + memory).sorted { $0.observedAt < $1.observedAt }
    }

    func readDiagnostic(for report: SentryAppHangReport) -> Diagnostic? {
        let id = report.id
        if let graph = state.withLock({ $0.memoryReports[id]?.graph }) {
            return graph
        }
        do {
            return try readMappedDiagnostic(id: .init(rawValue: id))
        } catch {
            SentrySDKLog.warning("Unable to reconstruct mapped app hang \(id): \(error)")
            return nil
        }
    }

    func readMappedDiagnostic(id: SentryHangPersistence.ID) throws -> Diagnostic? {
        let view = try readCollection(id: id)
        let images = try (0..<view.imageCount).map(view.image(at:))
        let frames = try (0..<view.frameCount).map(view.frame(at:))
        let nodes = try (0..<view.nodeCount).map(view.node(at:))

        return SentryAppHangFlameGraph.makePayload(
            images: images, frames: frames, nodes: nodes, attributedThreadID: SentryAppHangFlameGraph.mainThreadID
        )
    }

    func complete(_ report: SentryAppHangReport) {
        let id = report.id
        if state.withLock({ $0.memoryReports.removeValue(forKey: id) }) == nil {
            collections.removeDirectory(for: .init(rawValue: id))
        }
    }

    private func trimPendingReports(_ reports: [SentryAppHangReport]) {
        for expired in reports.sorted(by: { $0.observedAt < $1.observedAt }).dropLast(Self.maximumPendingReports) {
            collections.removeDirectory(for: .init(rawValue: expired.id))
        }
    }

    private func loadPendingReports() -> [SentryAppHangReport] {
        collections.listCollectionIDs().compactMap { id -> SentryAppHangReport? in
            guard !state.withLock({ $0.liveCollections.contains(id) }),
                  let checkpoint = try? readEpisode(id: id) else { return nil }
            let isFatal = checkpoint.isInferredFatal || (checkpoint.episode.outcome == .ongoing && previousFatalHang?.episode.id == id.rawValue)
            guard isFatal || checkpoint.episode.outcome == .recovered else { return nil }
            return SentryAppHangReport(episode: checkpoint, isFatal: isFatal)
        }
    }
}
