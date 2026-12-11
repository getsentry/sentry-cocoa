internal import _SentryPrivate
import Foundation

typealias SentryAppHangProfilerDependencies = ThreadInspectorProvider & DebugImageProvider & DateProviderProvider

/// Collects one profile at a time for an active V3 subscription. All capture, aggregation,
/// and serialization run on the sampling queue, never in the run-loop observer or on main.
final class SentryAppHangProfiler {
    typealias Diagnostic = Result<Data, SentryAppHangFlameGraph.Failure>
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

    // Lifecycle callbacks stop new captures immediately without waiting for an in-flight unwind.
    private let active = SentryMutex(true)

    // Accessed only from the sampling queue.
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

    func stop() {
        active.withLock { $0 = false }
    }

    private func sample(until deadline: TimeInterval) {
        nextSample = nil
        let started = dateProvider.systemUptime()
        guard active.withLock({ $0 }) else { return }
        guard started < deadline else {
            checkpoint(now: started)
            return
        }
        let canContinue = autoreleasepool {
            let threads = inspector.getCurrentThreadsWithStackTrace()
            guard active.withLock({ $0 }) else { return false }
            guard threads.contains(where: { $0.isMain?.boolValue == true && $0.stacktrace?.frames.contains(where: { $0.instructionAddress != nil }) == true }) else {
                return true
            }
            let images = imageProvider.getDebugImagesFromCacheForThreads(threads: threads)
            graphChanged = true
            return graph?.append(threads: threads, images: images) == true
        }
        let now = dateProvider.systemUptime()
        if lastCheckpoint.map({ now - $0 >= 1 }) != false || now >= deadline || !canContinue {
            checkpoint(now: now)
        }
        guard canContinue, now < deadline else { return }
        let item = DispatchWorkItem { [weak self] in self?.sample(until: deadline) }
        nextSample = item
        queue.dispatch(after: min(max(0, interval - (now - started)), deadline - now), workItem: item)
    }

    private func checkpoint(now: TimeInterval) {
        guard let persistence, let persistedEpisodeID, graphChanged else { return }
        lastCheckpoint = now
        graphChanged = false
        if let graph, let data = try? graph.encode() {
            persistence.store.writeDiagnostic(data, episodeID: persistedEpisodeID, observedAt: dateProvider.date())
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
        let diagnostic = encodeDiagnostic()
        if case .success(let data) = diagnostic {
            persistence?.store.writeDiagnostic(data, episodeID: episode.id)
        }
        if episode.outcome == .recovered {
            persistence?.store.stageRecovery(episodeID: episode.id)
        }
        onFinished(episode, diagnostic)
    }

    private func encodeDiagnostic() -> Diagnostic {
        guard let graph else { return .failure(.missingMainThread) }
        do {
            return .success(try graph.encode())
        } catch let failure as SentryAppHangFlameGraph.Failure {
            return .failure(failure)
        } catch {
            return .failure(.encodingFailed)
        }
    }
}
