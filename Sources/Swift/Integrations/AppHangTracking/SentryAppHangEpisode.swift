import Foundation

/// The observed state of a V3 hang. Eligibility does not imply that a report was sent.
struct SentryAppHangEpisode {
    enum Outcome {
        case ongoing
        case recovered
        case interrupted
    }

    let duration: SentryDuration
    let samplingEligible: Bool
    let reportingEligible: Bool
    let outcome: Outcome
}
