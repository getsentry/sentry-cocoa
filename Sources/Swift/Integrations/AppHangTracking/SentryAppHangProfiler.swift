internal import _SentryPrivate
import Foundation

typealias SentryAppHangProfilerDependencies = ThreadInspectorProvider & DebugImageProvider & DateProviderProvider

/// Collects one profile at a time for an active V3 subscription. All capture, aggregation,
/// and serialization run on the sampling queue, never in the run-loop observer or on main.
final class SentryAppHangProfiler {
    typealias Diagnostic = Result<Data, SentryAppHangFlameGraph.Failure>
    typealias Completion = (SentryAppHangEpisode, Diagnostic) -> Void

    private let interval: TimeInterval
    private let maxDuration: TimeInterval
    private let inspector: SentryThreadInspector
    private let imageProvider: SentryDebugImageProvider
    private let dateProvider: SentryCurrentDateProvider
    private let queue: SentryDispatchQueueWrapper
    private let onFinished: Completion

    // Lifecycle callbacks stop new captures immediately without waiting for an in-flight unwind.
    private let active = SentryMutex(true)

    // Accessed only from the sampling queue.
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
        queue.dispatchAsync { [self] in
            switch episode.outcome {
            case .ongoing:
                guard episode.isSamplingEligible, graph == nil, active.withLock({ $0 }) else { return }
                graph = SentryAppHangFlameGraph()
                sample(until: dateProvider.systemUptime() + maxDuration)
            case .recovered, .interrupted:
                finish(episode)
            }
        }
    }

    func stop() {
        active.withLock { $0 = false }
    }

    private func sample(until deadline: TimeInterval) {
        nextSample = nil
        let started = dateProvider.systemUptime()
        guard active.withLock({ $0 }), started < deadline else { return }
        let canContinue = autoreleasepool {
            let threads = inspector.getCurrentThreadsWithStackTrace()
            guard active.withLock({ $0 }) else { return false }
            let images = imageProvider.getDebugImagesFromCacheForThreads(threads: threads)
            return graph?.append(threads: threads, images: images) == true
        }
        let now = dateProvider.systemUptime()
        guard canContinue, now < deadline else { return }
        let item = DispatchWorkItem { [weak self] in self?.sample(until: deadline) }
        nextSample = item
        queue.dispatch(after: min(max(0, interval - (now - started)), deadline - now), workItem: item)
    }

    private func finish(_ episode: SentryAppHangEpisode) {
        nextSample?.cancel()
        nextSample = nil
        defer { graph = nil }
        guard episode.isReportingEligible else { return }
        do {
            guard let graph else { throw SentryAppHangFlameGraph.Failure.missingMainThread }
            onFinished(episode, .success(try graph.encode()))
        } catch let failure as SentryAppHangFlameGraph.Failure {
            onFinished(episode, .failure(failure))
        } catch {
            onFinished(episode, .failure(.encodingFailed))
        }
    }
}
