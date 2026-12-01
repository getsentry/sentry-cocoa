import Foundation

/// The observed state of a V3 hang. Eligibility does not imply that a report was sent.
struct SentryAppHangEpisode {
    enum Outcome {
        case ongoing
        case recovered
        case interrupted
    }

    let id: UUID
    let duration: SentryDuration
    let samplingEligible: Bool
    let reportingEligible: Bool
    let outcome: Outcome

    init(id: UUID = UUID(), duration: SentryDuration, samplingEligible: Bool, reportingEligible: Bool, outcome: Outcome) {
        self.id = id
        self.duration = duration
        self.samplingEligible = samplingEligible
        self.reportingEligible = reportingEligible
        self.outcome = outcome
    }
}
