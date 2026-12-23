import Foundation

/// Coordinates App Hangs V3 recordings and makes pending reports available for delivery.
///
/// Tracks the latest reportable observation and finalizes each episode after sampling stops.
/// On launch, it infers a fatal hang only when previous-run app state corroborates an
/// unresolved episode and no crash was recorded.
///
/// The caller serializes episode updates and stops sampling before finalizing a recording.
/// The store does not detect hangs or send events.
final class SentryAppHangStore {
    typealias Diagnostic = SentryAppHangFlameGraph.Payload
    typealias DiagnosticResult = Result<Diagnostic, DiagnosticFailure>

    enum DiagnosticFailure: Error {
        case missingMainThread
        case persistence(Error)
    }

    private struct Recording {
        let crashHandlerEnabled: Bool
        var latest: SentryHangPersistence.Episode?
    }

    private struct State {
        var recordings: [UUID: Recording] = [:]
        var previousFatal: SentryHangPersistence.Episode?
    }

    private let fileManager: SentryFileManager
    private let crashReporterState: SentryCrashReporterState
    let runId: SentryCurrentRun.ID
    private let state = SentryMutex(State())
    private let reportQueue: SentryDispatchQueueWrapper
    private let persistence: SentryAppHangEpisodePersistence

    init(
        fileManager: SentryFileManager,
        runId: SentryCurrentRun.ID,
        crashReporterState: SentryCrashReporterState,
        reportQueue: SentryDispatchQueueWrapper,
        persistence: SentryAppHangEpisodePersistence
    ) {
        self.reportQueue = reportQueue
        self.fileManager = fileManager
        self.crashReporterState = crashReporterState
        self.runId = runId
        self.persistence = persistence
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
            do {
                try persistence.publishEpisode(checkpoint)
            } catch {
                SentrySDKLog.warning("Unable to persist app hang checkpoint \(episode.id): \(error)")
            }
        }
        state.withLock { $0.recordings[episode.id] = recording }
    }

    private func startRecording(_ episode: SentryAppHangEpisode) -> Recording {
        let crashHandlerEnabled = crashReporterState.installed
        persistence.startRecording(id: .init(rawValue: episode.id), createdAt: episode.observedAt)
        return Recording(crashHandlerEnabled: crashHandlerEnabled)
    }

    func makeRecorder(for episodeID: UUID) -> SentryHangStackRecorder? {
        persistence.recordingBackend(for: .init(rawValue: episodeID)).map { SentryHangStackRecorder(backend: $0) }
    }

    func finishRecording(for episodeID: UUID, completion: @escaping (DiagnosticResult) -> Void) {
        guard let recording = state.withLock({ $0.recordings.removeValue(forKey: episodeID) }) else { return }
        let id = SentryHangPersistence.ID(rawValue: episodeID)
        reportQueue.dispatchAsync { [persistence] in
            let result: DiagnosticResult
            do {
                let diagnostic = try persistence.finishRecording(id: id, checkpoint: recording.latest)
                result = diagnostic.map { .success($0) } ?? .failure(.missingMainThread)
            } catch {
                result = .failure(.persistence(error))
            }
            // Only reportable hangs have a checkpoint.
            if recording.latest != nil {
                completion(result)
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
        guard currentAppState.runId == runId, !crashedLastLaunch,
              let previous = fileManager.readPreviousAppState(), previous.runId != nil else { return nil }
        if let previousFatalHang { return previousFatalHang }
        var candidate: SentryHangPersistence.Episode?
        for id in persistence.persistedEpisodeIDs() {
            do {
                guard let checkpoint = try persistence.readEpisode(id: id), !checkpoint.isInferredFatal,
                      isFatal(checkpoint, previous: previous, current: currentAppState),
                      candidate.map({ $0.episode.observedAt < checkpoint.episode.observedAt }) != false else { continue }
                candidate = checkpoint
            } catch SentryAppHangEpisodePersistenceError.unsupportedVersion {
                SentrySDKLog.debug("Skipping fatal app hang classification for \(id) with an unsupported episode version")
            } catch {
                SentrySDKLog.error("Unable to read app hang \(id) for fatal classification: \(error)")
            }
        }
        guard var candidate else { return nil }
        let id = SentryHangPersistence.ID(rawValue: candidate.episode.id)
        do {
            // Commit before session and watchdog decisions. The next launch can rotate the
            // original app state out even if this launch exits before report restoration.
            guard try persistence.markInferredFatal(id: id) else { return nil }
        } catch {
            SentrySDKLog.warning("Unable to persist fatal app hang classification for \(id): \(error)")
            return nil
        }
        candidate.isInferredFatal = true
        state.withLock { $0.previousFatal = candidate }
        return candidate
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
            let cutoff = now.addingTimeInterval(-30 * 24 * 60 * 60)
            let episodes = persistence.pruneCollections(before: cutoff).compactMap { id in
                restoreEpisode(id: id)
            }
            persistence.trimPersistedEpisodes(episodes)
        }
    }

    private func restoreEpisode(id: SentryHangPersistence.ID) -> SentryHangPersistence.Episode? {
        do {
            if let checkpoint = try persistence.readEpisode(id: id) {
                if checkpoint.isInferredFatal || checkpoint.episode.outcome == .recovered {
                    return checkpoint
                }
                if checkpoint.runId == runId { return nil }
            }
        } catch SentryAppHangEpisodePersistenceError.unsupportedVersion {
            return nil
        } catch {
            SentrySDKLog.warning("Removing unreadable app hang episode \(id): \(error)")
        }
        persistence.removePersistedEpisode(id: id)
        return nil
    }

    // MARK: - Pending reports

    func pendingReports() -> [SentryAppHangReport] {
        persistence.pendingEpisodes().map {
            SentryAppHangReport(episode: $0, isFatal: $0.isInferredFatal)
        }.sorted { $0.observedAt < $1.observedAt }
    }

    func readDiagnostic(for report: SentryAppHangReport) -> Diagnostic? {
        do {
            return try persistence.readDiagnostic(id: .init(rawValue: report.id))
        } catch {
            SentrySDKLog.warning("Unable to reconstruct app hang \(report.id): \(error)")
            return nil
        }
    }

    func complete(_ report: SentryAppHangReport) {
        persistence.complete(id: .init(rawValue: report.id))
    }
}
