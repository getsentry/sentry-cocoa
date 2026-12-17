import Foundation

/// Tracks active delays and the recovery of an episode that outlasts foreground observation.
struct SentryAppHangObservation {
    private enum State {
        case idle
        case ongoing(SentryAppHangEpisode?)
        case awaitingRecovery(SentryAppHangEpisode)
        case inactive
        case interrupted
    }

    private var state = State.idle
    private var isActive = true
    private var lastProgress: TimeInterval?
    private let profilingThreshold: SentryDuration
    private let reportingThreshold: SentryDuration
    private let tracksProgress: Bool

    init(profilingThreshold: SentryDuration, reportingThreshold: SentryDuration, tracksProgress: Bool = false) {
        self.profilingThreshold = profilingThreshold
        self.reportingThreshold = reportingThreshold
        self.tracksProgress = tracksProgress
    }

    /// Reports eligibility changes, recovery, and optionally progress while reportable.
    mutating func observe(_ delay: SentryRunLoopDelay) -> SentryAppHangEpisode? {
        let previous: SentryAppHangEpisode?
        switch state {
        case .interrupted, .inactive:
            return nil
        case .awaitingRecovery(let foreground):
            guard !delay.isOngoing else { return nil }
            state = isActive ? .idle : .inactive
            return foreground.endingObservation(with: .recovered)
        case .idle:
            // A new observer can join a shared subscription after a delay has already started.
            // Only report recovery for delays this observer saw while they were ongoing.
            guard delay.isOngoing else { return nil }
            previous = nil
        case .ongoing(let episode):
            previous = episode
        }

        let duration = SentryDuration.seconds(delay.duration)
        let isSamplingEligible = previous?.isSamplingEligible == true || (delay.isOngoing && duration >= profilingThreshold)
        let isReportingEligible = previous?.isReportingEligible == true || duration >= reportingThreshold
        let isEligible = isSamplingEligible || isReportingEligible
        guard previous != nil || isEligible else {
            // Remember below-threshold delays because recovery may be the first time they qualify for reporting.
            state = delay.isOngoing ? .ongoing(nil) : .idle
            return nil
        }
        let episode = SentryAppHangEpisode(
            id: previous?.id ?? UUID(),
            duration: duration,
            isSamplingEligible: isSamplingEligible,
            isReportingEligible: isReportingEligible,
            outcome: delay.isOngoing ? .ongoing : .recovered
        )
        state = delay.isOngoing ? .ongoing(episode) : .idle
        let eligibilityChanged = previous?.isSamplingEligible != isSamplingEligible || previous?.isReportingEligible != isReportingEligible
        let progressed = tracksProgress && isReportingEligible && lastProgress.map { delay.duration - $0 >= 1 } == true
        guard !delay.isOngoing || eligibilityChanged || progressed else { return nil }
        lastProgress = delay.isOngoing ? delay.duration : nil
        return episode
    }

    /// Only keep a reportable episode after deactivation. Its final duration is the last observed foreground delay.
    mutating func pause(backgrounded: Bool) -> (retained: Bool, update: SentryAppHangEpisode?) {
        isActive = false
        lastProgress = nil
        let outcome: SentryAppHangEpisode.Outcome = backgrounded ? .backgrounded : .paused
        switch state {
        case .ongoing(let foreground?) where foreground.isReportingEligible:
            let update = foreground.endingObservation(with: outcome)
            state = .awaitingRecovery(update)
            return (true, update)
        case .awaitingRecovery(let foreground):
            guard backgrounded, foreground.outcome == .paused else { return (true, nil) }
            let update = foreground.endingObservation(with: .backgrounded)
            state = .awaitingRecovery(update)
            return (true, update)
        case .ongoing(let foreground):
            state = .inactive
            return (false, foreground?.endingObservation(with: .interrupted))
        default:
            state = .inactive
            return (false, nil)
        }
    }

    mutating func resume() {
        isActive = true
        if case .inactive = state { state = .idle }
    }

    mutating func interrupt() -> SentryAppHangEpisode? {
        defer { state = .interrupted }
        switch state {
        case .ongoing(let episode?), .awaitingRecovery(let episode):
            return episode.endingObservation(with: .interrupted)
        default:
            return nil
        }
    }
}
