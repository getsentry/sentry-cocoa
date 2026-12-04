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
            // A stopped run-loop subscription can still send an end callback to a new observer.
            guard delay.isOngoing else { return nil }
            previous = nil
        case .ongoing(let episode):
            previous = episode
        }

        let duration = SentryDuration.seconds(delay.duration)
        let samplingEligible = previous?.samplingEligible == true || (delay.isOngoing && duration >= profilingThreshold)
        let reportingEligible = previous?.reportingEligible == true || duration >= reportingThreshold
        guard previous != nil || samplingEligible || reportingEligible else {
            state = delay.isOngoing ? .ongoing(nil) : .idle
            return nil
        }
        let episode = SentryAppHangEpisode(
            id: previous?.id ?? UUID(),
            duration: duration,
            samplingEligible: samplingEligible,
            reportingEligible: reportingEligible,
            outcome: delay.isOngoing ? .ongoing : .recovered
        )
        state = delay.isOngoing ? .ongoing(episode) : .idle

        guard !delay.isOngoing || previous?.samplingEligible != samplingEligible || previous?.reportingEligible != reportingEligible else { return nil }
        return episode
    }

    /// Stops observation without claiming recovery or counting time spent inactive.
    mutating func interrupt() -> SentryAppHangEpisode? {
        defer { state = .interrupted }
        guard case .ongoing(let previous?) = state else { return nil }
        return SentryAppHangEpisode(
            id: previous.id,
            duration: previous.duration,
            samplingEligible: previous.samplingEligible,
            reportingEligible: previous.reportingEligible,
            outcome: .interrupted
        )
    }
}
