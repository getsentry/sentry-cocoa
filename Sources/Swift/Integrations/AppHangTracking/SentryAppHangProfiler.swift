internal import _SentryPrivate
import Foundation

typealias SentryAppHangProfilerDependencies = ThreadInspectorProvider & DebugImageProvider & DateProviderProvider

/// Collects one profile at a time for an active V3 subscription. Capture and aggregation run
/// on the sampling queue, never in the run-loop observer or on main.
final class SentryAppHangProfiler {
    enum Failure: Error {
        case missingMainThread
        case persistence(SentryAppHangStore.DiagnosticEncodingFailure)
    }

    typealias Diagnostic = Result<SentryAppHangFlameGraph.Payload, Failure>
    typealias Completion = (SentryAppHangEpisode, Diagnostic) -> Void

    struct Persistence {
        let store: SentryAppHangStore
        let context: () -> SentryAppHangRecord.Context
    }

    private let interval: TimeInterval
    private let maxDuration: TimeInterval
    private let inspector: SentryThreadInspector
    private let imageProvider: SentryDebugImageProvider
    private let dateProvider: SentryCurrentDateProvider
    private let queue: SentryDispatchQueueWrapper
    private let onFinished: Completion
    private let persistence: Persistence?

    private let active = SentryMutex(true)

    // Accessed only from the sampling queue. Keep the graph after sampling stops so a later
    // reporting-threshold update can't start a second profile for the same hang.
    private var graph: SentryAppHangFlameGraph?
    private var nextSample: DispatchWorkItem?
    private var persistedEpisodeID: UUID?
    private var lastCheckpoint: TimeInterval?
    private var graphChanged = false

    init(interval: TimeInterval, maxDuration: TimeInterval, dependencies: SentryAppHangProfilerDependencies,
         queue: SentryDispatchQueueWrapper, persistence: Persistence? = nil, onFinished: @escaping Completion) {
        self.interval = interval
        self.maxDuration = maxDuration
        inspector = dependencies.threadInspector
        imageProvider = dependencies.debugImageProvider
        dateProvider = dependencies.dateProvider
        self.queue = queue
        self.persistence = persistence
        self.onFinished = onFinished
    }

    func observe(_ episode: SentryAppHangEpisode) {
        queue.dispatchAsync { [self] in
            switch episode.outcome {
            case .ongoing:
                guard active.withLock({ $0 }) else { return }
                if episode.isReportingEligible, persistedEpisodeID == nil, let persistence {
                    persistedEpisodeID = persistence.store.record(episode, observedAt: dateProvider.date(), context: persistence.context)?.id
                    checkpoint(now: dateProvider.systemUptime())
                }
                guard episode.isSamplingEligible, graph == nil else { return }
                graph = SentryAppHangFlameGraph()
                sample(until: dateProvider.systemUptime() + maxDuration)
            case .recovered, .interrupted:
                finish(episode)
            }
        }
    }

    /// Closing a subscription must not wait for an in-flight unwind. The observer may still
    /// deliver an interruption afterward, so keep the partial diagnostics available to `finish`.
    func stop() {
        active.withLock { $0 = false }
    }

    private func sample(until deadline: TimeInterval) {
        nextSample = nil
        let started = dateProvider.systemUptime()
        guard active.withLock({ $0 }) else { return }
        guard started < deadline else {
            SentrySDKLog.debug("App Hangs V3 sampling reached its duration limit")
            checkpoint(now: started)
            return
        }
        // Release temporary capture objects per sample rather than retaining them across a long hang.
        let canContinue = autoreleasepool {
            let threads = inspector.getCurrentThreadsWithStackTrace()
            // Don't add this sample if observation ended while the inspector was unwinding stacks.
            guard active.withLock({ $0 }) else { return false }
            guard threads.contains(where: { $0.isMain?.boolValue == true && $0.stacktrace?.frames.contains(where: { $0.instructionAddress != nil }) == true }) else {
                return true
            }
            let images = imageProvider.getDebugImagesFromCacheForThreads(threads: threads)
            graphChanged = true
            guard graph?.append(threads: threads, images: images) == true else {
                SentrySDKLog.debug("App Hangs V3 sampling ended: flame graph no longer accepts samples")
                return false
            }
            return true
        }
        let now = dateProvider.systemUptime()
        if lastCheckpoint.map({ now - $0 >= 1 }) != false || now >= deadline || !canContinue {
            checkpoint(now: now)
        }
        guard canContinue else { return }
        guard now < deadline else {
            SentrySDKLog.debug("App Hangs V3 sampling reached its duration limit")
            return
        }
        // Use one-shot work rather than a repeating timer so each capture can decide whether
        // to schedule another sample. Recovery or interruption only has one pending item to cancel.
        let item = DispatchWorkItem { [weak self] in self?.sample(until: deadline) }
        nextSample = item
        // The interval is between sample starts. Count capture and aggregation time toward it.
        queue.dispatch(after: min(max(0, interval - (now - started)), deadline - now), workItem: item)
    }

    private func checkpoint(now: TimeInterval) {
        guard let persistence, let persistedEpisodeID, graphChanged else { return }
        lastCheckpoint = now
        graphChanged = false
        if let payload = graph?.makePayload() {
            _ = persistence.store.writeDiagnostic(payload, episodeID: persistedEpisodeID, observedAt: dateProvider.date())
        }
    }

    private func finish(_ episode: SentryAppHangEpisode) {
        nextSample?.cancel()
        nextSample = nil
        defer {
            graph = nil
            graphChanged = false
            persistedEpisodeID = nil
            lastCheckpoint = nil
        }
        guard episode.isReportingEligible else { return }
        if let persistence {
            guard persistence.store.record(episode, observedAt: dateProvider.date(), context: persistence.context) != nil else { return }
        }
        let diagnostic: Diagnostic
        if let payload = graph?.makePayload() {
            if let persistence, case .failure(let failure) = persistence.store.writeDiagnostic(payload, episodeID: episode.id) {
                diagnostic = .failure(.persistence(failure))
            } else {
                diagnostic = .success(payload)
            }
        } else {
            diagnostic = .failure(.missingMainThread)
        }
        if episode.outcome == .recovered {
            persistence?.store.stageRecovery(episodeID: episode.id)
        }
        onFinished(episode, diagnostic)
    }
}
