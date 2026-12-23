import Foundation

typealias SentryAppHangTrackerHandler = (_ hang: SentryAppHang) -> Void
typealias SentryAppHangEpisodeHandler = (_ token: SentryAppHangTrackerObserverToken, _ episode: SentryAppHangEpisode) -> Void
typealias SentryAppHangTrackerDependencies = AnyObject & SentryAppHangProfilerDependencies & DispatchQueueWrapperProvider
typealias SentryAppHangTrackerObserverToken = UUID

// In test/debug builds we use a protocol so that the tracker can be replaced with a mock.
// In release builds the protocol indirection is eliminated via a typealias.
#if DEBUG // Test support.
protocol SentryAppHangTracker {
    func addObserver(
        threshold: TimeInterval,
        handler: @escaping SentryAppHangTrackerHandler
    ) -> SentryAppHangTrackerObserverToken
    func addObserver(
        onDiagnostic: @escaping SentryAppHangProfiler.Completion,
        handler: @escaping SentryAppHangEpisodeHandler
    ) -> SentryAppHangTrackerObserverToken?
    func pauseEpisodeObserver(token: SentryAppHangTrackerObserverToken, backgrounded: Bool) -> Bool
    func resumeObserver(token: SentryAppHangTrackerObserverToken)
    func removeObserver(token: SentryAppHangTrackerObserverToken)
}

extension SentryDefaultAppHangTracker: SentryAppHangTracker { }
#else
typealias SentryAppHangTracker = SentryDefaultAppHangTracker
#endif

/// Shares a run-loop subscription between threshold observers and the V3 profiling session.
final class SentryDefaultAppHangTracker {
    // MARK: - Types

    private struct HangObserver {
        let threshold: TimeInterval
        let handler: SentryAppHangTrackerHandler
        var hasBeenNotified = false
    }

    private struct EpisodeObserver {
        let onDiagnostic: SentryAppHangProfiler.Completion
        let handler: SentryAppHangEpisodeHandler
        enum Status {
            case active
            case paused(awaitingRecoveryOf: UUID?)
        }
        var status = Status.active

        var isActive: Bool {
            if case .active = status { return true }
            return false
        }

        func receives(_ episode: SentryAppHangEpisode) -> Bool {
            switch status {
            case .active: return true
            case .paused(let id): return id == episode.id && episode.outcome != .ongoing
            }
        }
    }

    private struct Observers {
        var generation = UUID()
        var hangObservers: [SentryAppHangTrackerObserverToken: HangObserver] = [:]
        var episodeObservers: [SentryAppHangTrackerObserverToken: EpisodeObserver] = [:]
        var observation: SentryAppHangObservation?

        var isEmpty: Bool {
            hangObservers.isEmpty && episodeObservers.isEmpty
        }

        var hasActiveEpisodeObserver: Bool {
            episodeObservers.values.contains { $0.isActive }
        }
    }

    // MARK: - State

    private let options: SentryHangOptions
    // The dependency container owns this tracker. Only episode observers need the profiler.
    private weak var profilerDependencies: SentryAppHangTrackerDependencies?
    private var profiler: SentryAppHangProfiler?
    // nil means no caller owns delivery. An empty array means the owner has no backlog.
    private let pending = SentryMutex<[() -> Void]?>(nil)
    private let dispatchQueueWrapper: SentryDispatchQueueWrapper
    private let dateProvider: SentryCurrentDateProvider
    private let runLoopDelayTracker: SentryRunLoopDelayTracker
    private var runLoopDelayTrackerObserverToken: SentryRunLoopDelayTrackerObserverToken?
    private let observers = SentryMutex(Observers())

    // MARK: - Implementation

    init(runLoopDelayTracker: SentryRunLoopDelayTracker, options: SentryHangOptions, dependencies: SentryAppHangTrackerDependencies) {
        self.options = options
        profilerDependencies = dependencies
        dispatchQueueWrapper = dependencies.dispatchQueueWrapper
        dateProvider = dependencies.dateProvider
        self.runLoopDelayTracker = runLoopDelayTracker
    }

    /// Adds an observer for app hangs exceeding the given threshold.
    ///
    /// Each observer is notified exactly once with `.started` when the hang begins,
    /// and once with `.ended` when it resolves — unless the app exits first.
    ///
    /// - Parameter threshold: Minimum hang duration in seconds before the observer is notified.
    /// - Parameter handler: Called on a **background queue** with hang information.
    /// - Precondition: Must be called on main queue.
    func addObserver(threshold: TimeInterval, handler: @escaping SentryAppHangTrackerHandler) -> SentryAppHangTrackerObserverToken {
        let token = SentryAppHangTrackerObserverToken()
        let observer = HangObserver(threshold: threshold, handler: handler)
        observers.withLock { $0.hangObservers[token] = observer }
        startIfNecessary()
        return token
    }

    /// All V3 observers share one episode and one set of samples for each run-loop delay.
    /// - Precondition: Must be called on main queue.
    func addObserver(
        onDiagnostic: @escaping SentryAppHangProfiler.Completion,
        handler: @escaping SentryAppHangEpisodeHandler
    ) -> SentryAppHangTrackerObserverToken? {
        if profiler == nil, let profilerDependencies {
            profiler = SentryAppHangProfiler(
                interval: options.profilingSampleInterval.timeInterval,
                maxDuration: options.profilingMaxDuration.timeInterval,
                dependencies: profilerDependencies
            )
        }
        guard profiler != nil else {
            SentrySDKLog.warning("Unable to create the V3 app hang profiler")
            return nil
        }
        let token = SentryAppHangTrackerObserverToken()
        observers.withLock { state in
            if state.observation == nil {
                state.observation = SentryAppHangObservation(
                    profilingThreshold: options.profilingThreshold,
                    reportingThreshold: options.reportingThreshold
                )
            } else {
                state.observation?.resume()
            }
            state.episodeObservers[token] = EpisodeObserver(onDiagnostic: onDiagnostic, handler: handler)
        }
        startIfNecessary()
        return token
    }

    /// Keep a reportable episode subscribed only for its eventual recovery.
    func pauseEpisodeObserver(token: SentryAppHangTrackerObserverToken, backgrounded: Bool) -> Bool {
        let (retained, deliver) = observers.withLock { state -> (Bool, (() -> Void)?) in
            guard state.episodeObservers[token] != nil else { return (false, nil) }
            let episodeID = state.observation?.reportableEpisodeID
            state.episodeObservers[token]?.status = .paused(awaitingRecoveryOf: episodeID)
            if state.hasActiveEpisodeObserver {
                return (episodeID != nil, nil)
            }
            guard let result = state.observation?.pause(backgrounded: backgrounded, at: dateProvider.date()) else {
                return (false, nil)
            }
            return (result.retained, result.update.flatMap { enqueue($0, for: state.episodeObservers) })
        }
        deliver?()
        return retained
    }

    func resumeObserver(token: SentryAppHangTrackerObserverToken) {
        observers.withLock { state in
            guard state.episodeObservers[token] != nil else { return }
            state.episodeObservers[token]?.status = .active
            state.observation?.resume()
        }
    }

    /// An integration can be released off main while the main thread is hung.
    /// Only the last subscriber can stop the shared profiler.
    func removeObserver(token: SentryAppHangTrackerObserverToken) {
        observers.withLock { state in
            if state.episodeObservers.count == 1, state.episodeObservers[token] != nil {
                profiler?.stopSampling()
            }
        }
        dispatchQueueWrapper.dispatchAsyncOnMainQueueIfNotMainThread { [self] in
            removeObserverOnMain(token: token)
        }
    }

    private func removeObserverOnMain(token: SentryAppHangTrackerObserverToken) {
        typealias RemovedObservers = (hang: HangObserver?, episode: EpisodeObserver?)
        // Release handlers outside the lock because their deinit chains can re-enter the tracker.
        let (removed, isEmpty, deliver) = observers.withLock { state -> (RemovedObservers, Bool, (() -> Void)?) in
            let hang = state.hangObservers.removeValue(forKey: token)
            let observer = state.episodeObservers.removeValue(forKey: token)
            if state.isEmpty { state.generation = UUID() }
            guard let observer else { return ((hang, nil), state.isEmpty, nil) }

            var deliver: (() -> Void)?
            if state.episodeObservers.isEmpty {
                if let update = state.observation?.interrupt(at: dateProvider.date()) {
                    let interruption = enqueue(update, for: [token: observer])
                    deliver = {
                        SentrySDKLog.debug("Removing V3 app hang observer interrupted an ongoing \(update.episode.duration.timeInterval)s episode")
                        interruption?()
                    }
                } else {
                    deliver = { SentrySDKLog.debug("Removed V3 app hang observer with no eligible episode to interrupt") }
                }
                state.observation = nil
            } else if observer.isActive, !state.hasActiveEpisodeObserver,
                      let update = state.observation?.pause(backgrounded: false, at: dateProvider.date()).update {
                deliver = enqueue(update, for: state.episodeObservers)
            }
            return ((hang, observer), state.isEmpty, deliver)
        }

        withExtendedLifetime(removed) {
            if isEmpty { stopIfRunning() }
        }
        deliver?()
    }

    // Commit delivery order under the tracker lock. Call the profiler and observers outside it.
    private func enqueue(
        _ update: SentryAppHangObservation.Update,
        for recipients: [SentryAppHangTrackerObserverToken: EpisodeObserver]
    ) -> (() -> Void)? {
        guard let profiler else { return nil }
        let episode = update.episode
        let deliver = {
            profiler.observe(update) { episode, diagnostic in
                for observer in recipients.values where observer.receives(episode) {
                    observer.onDiagnostic(episode, diagnostic)
                }
            }
            SentrySDKLog.debug("V3 app hang \(episode.outcome): \(episode.duration.timeInterval)s, sampling eligible: \(update.isSamplingEligible), reporting eligible: \(update.isReportingEligible)")
            for (token, observer) in recipients where observer.receives(episode) {
                observer.handler(token, episode)
            }
        }
        return pending.withLock { backlog in
            if backlog != nil {
                backlog?.append(deliver)
                return nil
            }
            backlog = []
            return { [pending] in
                deliver()
                while let batch = pending.withLock({ backlog -> [() -> Void]? in
                    guard let batch = backlog, !batch.isEmpty else {
                        backlog = nil
                        return nil
                    }
                    backlog = []
                    return batch
                }) {
                    batch.forEach { $0() }
                }
            }
        }
    }

    /// - Precondition: Must be called on main queue
    private func startIfNecessary() {
        guard runLoopDelayTrackerObserverToken == nil else { return }
        let generation = observers.withLock { $0.generation }
        runLoopDelayTrackerObserverToken = runLoopDelayTracker.addObserver { [weak self] delay in
            self?.processDelay(delay: delay, generation: generation)
        }
    }

    /// - Precondition: Must be called on main queue
    private func stopIfRunning() {
        guard let token = runLoopDelayTrackerObserverToken else { return }
        runLoopDelayTracker.removeObserver(token: token)
        runLoopDelayTrackerObserverToken = nil
    }

    private func processDelay(delay: SentryRunLoopDelay, generation: UUID) {
        // Collect notifications under the lock but invoke handlers outside the critical section
        // to avoid deadlocks if a handler calls addObserver/removeObserver.
        let notifications: [() -> Void] = observers.withLock { observers in
            guard observers.generation == generation else { return [] }
            var notifications: [() -> Void] = []
            for (token, observer) in observers.hangObservers {
                let isHang = delay.isOngoing && (observer.hasBeenNotified || delay.duration > observer.threshold)
                guard isHang != observer.hasBeenNotified else { continue }
                observers.hangObservers[token]?.hasBeenNotified = isHang
                let hang = SentryAppHang(duration: delay.duration, state: isHang ? .started : .ended)
                notifications.append { observer.handler(hang) }
            }
            if let update = observers.observation?.observe(delay),
               let deliver = enqueue(update, for: observers.episodeObservers) {
                notifications.append(deliver)
            }
            return notifications
        }
        notifications.forEach { $0() }
    }
}
