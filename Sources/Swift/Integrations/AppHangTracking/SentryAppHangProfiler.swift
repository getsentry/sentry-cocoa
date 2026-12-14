internal import _SentryPrivate
import Foundation

typealias SentryAppHangProfilerDependencies = ThreadInspectorProvider & DebugImageProvider & DateProviderProvider

/// Collects one profile at a time for an active V3 subscription. Capture and aggregation run
/// on the sampling queue, never in the run-loop observer or on main.
final class SentryAppHangProfiler {
    enum Failure: Error {
        case missingMainThread
    }

    typealias Diagnostic = Result<SentryAppHangFlameGraph.Payload, Failure>
    typealias Completion = (SentryAppHangEpisode, Diagnostic) -> Void

    private let interval: TimeInterval
    private let maxDuration: TimeInterval
    private let inspector: SentryThreadInspector
    private let imageProvider: SentryDebugImageProvider
    private let dateProvider: SentryCurrentDateProvider
    private let queue: SentryDispatchQueueWrapper
    private let onFinished: Completion

    private struct SamplingState {
        var generation: UInt = 0
        var isStopped = false
    }

    private let sampling = SentryMutex(SamplingState())

    // Accessed only from the sampling queue. Keep the graph after sampling stops so a later
    // reporting-threshold update can't start a second profile for the same hang.
    private var graph: SentryAppHangFlameGraph?
    private var nextSample: DispatchWorkItem?

    init(interval: TimeInterval, maxDuration: TimeInterval, dependencies: SentryAppHangProfilerDependencies,
         queue: SentryDispatchQueueWrapper, onFinished: @escaping Completion) {
        self.interval = interval
        self.maxDuration = maxDuration
        inspector = dependencies.threadInspector
        imageProvider = dependencies.debugImageProvider
        dateProvider = dependencies.dateProvider
        self.queue = queue
        self.onFinished = onFinished
    }

    func observe(_ episode: SentryAppHangEpisode) {
        switch episode.outcome {
        case .ongoing:
            guard episode.isSamplingEligible else { return }
            let generation = sampling.withLock { $0.generation }
            queue.dispatchAsync { [self] in
                guard graph == nil, canSample(generation) else { return }
                graph = SentryAppHangFlameGraph()
                sample(generation: generation, until: dateProvider.systemUptime() + maxDuration)
            }
        case .recovered, .interrupted:
            // Invalidate queued and in-flight samples now. Another hang may start before
            // the sampling queue processes this episode's terminal update.
            sampling.withLock { $0.generation &+= 1 }
            queue.dispatchAsync { [self] in finish(episode) }
        }
    }

    /// Closing a subscription must not wait for an in-flight unwind. The observer may still
    /// deliver an interruption afterward, so keep the partial diagnostics available to `finish`.
    func stop() {
        sampling.withLock { $0.isStopped = true }
    }

    private func canSample(_ generation: UInt) -> Bool {
        sampling.withLock { !$0.isStopped && $0.generation == generation }
    }

    private func sample(generation: UInt, until deadline: TimeInterval) {
        nextSample = nil
        let started = dateProvider.systemUptime()
        guard canSample(generation) else { return }
        guard started < deadline else {
            SentrySDKLog.debug("App Hangs V3 sampling reached its duration limit")
            return
        }
        // Release temporary capture objects per sample rather than retaining them across a long hang.
        let canContinue = autoreleasepool {
            let threads = inspector.getCurrentThreadsWithStackTrace()
            // Don't add this sample if observation ended while the inspector was unwinding stacks.
            guard canSample(generation) else { return false }
            let images = imageProvider.getDebugImagesFromCacheForThreads(threads: threads)
            guard graph?.append(threads: threads, images: images) == true else {
                SentrySDKLog.debug("App Hangs V3 sampling ended: flame graph no longer accepts samples")
                return false
            }
            return true
        }
        guard canContinue else { return }
        let now = dateProvider.systemUptime()
        guard now < deadline else {
            SentrySDKLog.debug("App Hangs V3 sampling reached its duration limit")
            return
        }
        // Use one-shot work rather than a repeating timer so each capture can decide whether
        // to schedule another sample. Recovery or interruption only has one pending item to cancel.
        let item = DispatchWorkItem { [weak self] in self?.sample(generation: generation, until: deadline) }
        nextSample = item
        // The interval is between sample starts. Count capture and aggregation time toward it.
        queue.dispatch(after: min(max(0, interval - (now - started)), deadline - now), workItem: item)
    }

    private func finish(_ episode: SentryAppHangEpisode) {
        nextSample?.cancel()
        nextSample = nil
        defer { graph = nil }
        guard episode.isReportingEligible else { return }
        guard let payload = graph?.makePayload() else {
            onFinished(episode, .failure(.missingMainThread))
            return
        }
        onFinished(episode, .success(payload))
    }
}
