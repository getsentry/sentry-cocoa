import Foundation

/// An update about a single main run-loop delay observed by App Hangs V3.
struct SentryAppHangEpisode {
    enum Outcome {
        /// The main run loop has not returned to waiting.
        case ongoing
        /// The tracker observed the main run loop return to waiting.
        case recovered
        /// The app lost activity. Keep the foreground evidence but no longer count elapsed time.
        case paused
        /// UIKit confirmed the app entered the background. This is not recovery.
        case backgrounded
        /// Observation ended without seeing recovery, for example after SDK shutdown.
        case interrupted
    }

    let id: UUID

    /// The observed elapsed time of the delay. On interruption, this is the last
    /// measured duration, not an estimate of how long the hang ultimately lasted.
    let duration: SentryDuration

    /// Whether the delay reached the sampling threshold while still ongoing.
    /// Sampling can start before a hang qualifies for reporting to preserve early
    /// diagnostic context. A terminal update retains eligibility but cannot start sampling.
    let isSamplingEligible: Bool

    /// Whether the delay reached the reporting threshold, including on recovery.
    /// Once reached, eligibility stays true for the rest of the episode. It does not
    /// mean that a report was created or sent.
    let isReportingEligible: Bool

    let outcome: Outcome

    init(id: UUID = UUID(), duration: SentryDuration, isSamplingEligible: Bool, isReportingEligible: Bool, outcome: Outcome) {
        self.id = id
        self.duration = duration
        self.isSamplingEligible = isSamplingEligible
        self.isReportingEligible = isReportingEligible
        self.outcome = outcome
    }

    func endingObservation(with outcome: Outcome) -> Self {
        .init(id: id, duration: duration, isSamplingEligible: isSamplingEligible,
              isReportingEligible: isReportingEligible, outcome: outcome)
    }
}
