typealias SentryAppHangTrackerHandler = (_ hang: SentryAppHang) -> Void
typealias SentryAppHangEpisodeHandler = (_ episode: SentryAppHangEpisode) -> Void
typealias SentryAppHangTrackerObserverToken = UUID

// In test/debug builds we use a protocol so that the tracker can be replaced with a mock.
// In release builds the protocol indirection is eliminated via a typealias.
#if DEBUG // Test support.
protocol SentryAppHangTracker {
    func addObserver(threshold: TimeInterval, handler: @escaping SentryAppHangTrackerHandler) -> SentryAppHangTrackerObserverToken
    func addObserver(profilingThreshold: SentryDuration, reportingThreshold: SentryDuration, tracksProgress: Bool, handler: @escaping SentryAppHangEpisodeHandler) -> SentryAppHangTrackerObserverToken
    func pauseEpisodeObserver(token: SentryAppHangTrackerObserverToken, backgrounded: Bool) -> Bool
    func resumeEpisodeObserver(token: SentryAppHangTrackerObserverToken)
    func removeObserver(token: SentryAppHangTrackerObserverToken)
}

extension SentryDefaultAppHangTracker: SentryAppHangTracker { }
#else
typealias SentryAppHangTracker = SentryDefaultAppHangTracker
#endif

/// Debounces raw run-loop delays into hang notifications with per-observer thresholds.
final class SentryDefaultAppHangTracker {
    // MARK: - Types

    private enum ObserverEntry {
        case hang(threshold: TimeInterval, handler: SentryAppHangTrackerHandler, hasBeenNotified: Bool)
        case episode(SentryAppHangObservation, EpisodeDelivery)
    }

    private final class EpisodeDelivery {
        private let handler: SentryAppHangEpisodeHandler
        // nil means no caller owns delivery. An empty array means a caller owns it but has no backlog.
        private let pending = SentryMutex<[SentryAppHangEpisode]?>(nil)

        init(_ handler: @escaping SentryAppHangEpisodeHandler) {
            self.handler = handler
        }

        // Enqueue while committing the observation transition. Call the returned work outside the tracker lock.
        func enqueue(_ episode: SentryAppHangEpisode) -> (() -> Void)? {
            pending.withLock { pending in
                if pending != nil {
                    pending?.append(episode)
                    return nil
                }
                pending = []
                return { [self] in
                    handler(episode)
                    while let batch = self.pending.withLock({ pending -> [SentryAppHangEpisode]? in
                        guard let batch = pending, !batch.isEmpty else {
                            pending = nil
                            return nil
                        }
                        pending = []
                        return batch
                    }) {
                        batch.forEach(handler)
                    }
                }
            }
        }
    }

    private struct Observers {
        var generation = UUID()
        var entries: [SentryAppHangTrackerObserverToken: ObserverEntry] = [:]
    }

    // MARK: - State

    private let runLoopDelayTracker: SentryRunLoopDelayTracker
    private var runLoopDelayTrackerObserverToken: SentryRunLoopDelayTrackerObserverToken?
    private let observers = SentryMutex(Observers())

    // MARK: - Implementation

    init(runLoopDelayTracker: SentryRunLoopDelayTracker) {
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
        addObserver(.hang(threshold: threshold, handler: handler, hasBeenNotified: false))
    }

    /// Observes profiling and reporting eligibility changes and recovery on the polling queue.
    /// Removal interrupts an ongoing episode. If a callback is pending, it delivers the interruption next.
    /// - Precondition: Must be called on main queue.
    func addObserver(profilingThreshold: SentryDuration, reportingThreshold: SentryDuration, tracksProgress: Bool = false,
                     handler: @escaping SentryAppHangEpisodeHandler) -> SentryAppHangTrackerObserverToken {
        let observation = SentryAppHangObservation(profilingThreshold: profilingThreshold, reportingThreshold: reportingThreshold, tracksProgress: tracksProgress)
        return addObserver(.episode(observation, EpisodeDelivery(handler)))
    }

    /// Keep a reportable episode subscribed only for its eventual recovery.
    func pauseEpisodeObserver(token: SentryAppHangTrackerObserverToken, backgrounded: Bool) -> Bool {
        let (retained, deliver) = observers.withLock { state -> (Bool, (() -> Void)?) in
            guard case .episode(var observation, let delivery)? = state.entries[token] else { return (false, nil) }
            let (retained, update) = observation.pause(backgrounded: backgrounded)
            state.entries[token] = .episode(observation, delivery)
            return (retained, update.flatMap(delivery.enqueue))
        }
        deliver?()
        return retained
    }

    func resumeEpisodeObserver(token: SentryAppHangTrackerObserverToken) {
        observers.withLock { state in
            guard case .episode(var observation, let delivery)? = state.entries[token] else { return }
            observation.resume()
            state.entries[token] = .episode(observation, delivery)
        }
    }

    private func addObserver(_ entry: ObserverEntry) -> SentryAppHangTrackerObserverToken {
        let token = SentryAppHangTrackerObserverToken()
        observers.withLock { $0.entries[token] = entry }
        startIfNecessary()
        return token
    }

    /// Removes the observer with the given token
    ///
    /// - Precondition: Must be called on main queue
    func removeObserver(token: SentryAppHangTrackerObserverToken) {
        typealias Interruption = (episode: SentryAppHangEpisode, deliver: (() -> Void)?)
        // Prevent the removed handler from being deallocated inside `withLock`. Its deinit chain could re-enter the lock and deadlock.
        let (removed, isEmpty, interruption) = observers.withLock { observers -> (ObserverEntry?, Bool, Interruption?) in
            let removed = observers.entries.removeValue(forKey: token)
            let isEmpty = observers.entries.isEmpty
            if isEmpty {
                observers.generation = UUID()
            }
            guard case .episode(var observation, let delivery)? = removed, let episode = observation.interrupt() else {
                return (removed, isEmpty, nil)
            }
            return (removed, isEmpty, (episode, delivery.enqueue(episode)))
        }

        if isEmpty {
            stopIfRunning()
        }
        if let interruption {
            SentrySDKLog.debug("Removing V3 app hang observer interrupted an ongoing \(interruption.episode.duration.timeInterval)s episode")
            interruption.deliver?()
        } else if case .episode? = removed {
            SentrySDKLog.debug("Removed V3 app hang observer with no eligible episode to interrupt")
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
            for (token, entry) in observers.entries {
                switch entry {
                case .hang(let threshold, let handler, let hasBeenNotified):
                    let isHang = delay.isOngoing && (hasBeenNotified || delay.duration > threshold)
                    guard isHang != hasBeenNotified else { continue }
                    observers.entries[token] = .hang(threshold: threshold, handler: handler, hasBeenNotified: isHang)
                    let hang = SentryAppHang(duration: delay.duration, state: isHang ? .started : .ended)
                    notifications.append { handler(hang) }
                case .episode(var observation, let delivery):
                    let episode = observation.observe(delay)
                    observers.entries[token] = .episode(observation, delivery)
                    if let episode, let deliver = delivery.enqueue(episode) {
                        notifications.append(deliver)
                    }
                }
            }
            return notifications
        }
        notifications.forEach { $0() }
    }
}
