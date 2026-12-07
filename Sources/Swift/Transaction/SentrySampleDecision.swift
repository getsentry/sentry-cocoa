import Foundation

/// Trace sample decision flag.
@objc(SentrySampleDecision)
public enum SentrySampleDecision: UInt, Sendable {
    /// Used when the decision to sample a trace should be postponed.
    @objc(kSentrySampleDecisionUndecided)
    case undecided = 0

    /// The trace should be sampled.
    @objc(kSentrySampleDecisionYes)
    case yes = 1

    /// The trace should not be sampled.
    @objc(kSentrySampleDecisionNo)
    case no = 2
}
