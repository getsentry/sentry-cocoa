import Foundation

/// An update about a single main run-loop delay observed by App Hangs V3.
struct SentryAppHangEpisode {
    enum Outcome {
        /// The main run loop has not returned to waiting.
        case ongoing
        /// The tracker observed the main run loop return to waiting.
        case recovered
        /// Observation stopped before recovery was seen, for example when the app
        /// became inactive. The episode may have recovered later or ended in termination.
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
}
