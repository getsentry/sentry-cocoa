import Foundation

/// Tracks one uninterrupted interval of app activity. The app hang tracker serializes updates.
struct SentryAppHangObservation {
    private enum State {
        case idle
        case ongoing(SentryAppHangEpisode?)
        case interrupted
    }

    private var state = State.idle
    private let profilingThreshold: SentryDuration
    private let reportingThreshold: SentryDuration

    init(profilingThreshold: SentryDuration, reportingThreshold: SentryDuration) {
        self.profilingThreshold = profilingThreshold
        self.reportingThreshold = reportingThreshold
    }

    /// Returns an update when an episode first becomes eligible, crosses the other threshold,
    /// or recovers. A recovered delay cannot start sampling retroactively.
    mutating func observe(_ delay: SentryRunLoopDelay) -> SentryAppHangEpisode? {
        let previous: SentryAppHangEpisode?
        switch state {
        case .interrupted:
            return nil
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

        // Skip redundant polls, but deliver recovery so observers can finish an episode even if eligibility is unchanged.
        let samplingEligibilityChanged = previous?.isSamplingEligible != isSamplingEligible
        let reportingEligibilityChanged = previous?.isReportingEligible != isReportingEligible
        guard !delay.isOngoing || samplingEligibilityChanged || reportingEligibilityChanged else { return nil }
        return episode
    }

    /// Stops observation without claiming recovery or counting time spent inactive.
    mutating func interrupt() -> SentryAppHangEpisode? {
        defer { state = .interrupted }
        guard case .ongoing(let previous?) = state else { return nil }
        return SentryAppHangEpisode(
            id: previous.id,
            duration: previous.duration,
            isSamplingEligible: previous.isSamplingEligible,
            isReportingEligible: previous.isReportingEligible,
            outcome: .interrupted
        )
    }
}
