// swiftlint:disable missing_docs
internal import _SentryPrivate

/// The trace the SDK continues when no span is bound to the scope.
///
/// Events, logs, and outgoing requests captured without an active span use this trace, so they
/// stay connected to each other. Read it from ``Scope/propagationContext``.
@objc public final class SentryPropagationContext: NSObject {
    /// The id of the trace.
    @objc public let traceId: SentryId

    /// The id of the span that acts as the parent of data captured without an active span.
    @objc public let spanId: SpanId

    /// The sampling decision a hybrid SDK made for this trace, or `nil` when none was provided.
    let sampled: Bool?

    /// The random value a hybrid SDK used to make the sampling decision, or `nil` when none was
    /// provided.
    let sampleRand: Double?

    @_spi(Private) @objc public var traceHeader: TraceHeader {
        // Without a decision the header carries no sampled flag, same as sentry-java, so the
        // downstream service makes the sampling decision itself.
        let decision: SentrySampleDecision
        switch sampled {
        case .some(true): decision = .yes
        case .some(false): decision = .no
        case .none: decision = .undecided
        }
        return TraceHeader(trace: traceId, spanId: spanId, sampled: decision)
    }

    override init() {
        self.traceId = SentryId()
        self.spanId = SpanId()
        self.sampled = nil
        self.sampleRand = nil
    }

    init(traceId: SentryId, spanId: SpanId, sampled: Bool? = nil, sampleRand: Double? = nil) {
        self.traceId = traceId
        self.spanId = spanId
        self.sampled = sampled
        if let sampleRand, !(0..<1).contains(sampleRand) {
            // A value outside of [0, 1) would make downstream SDKs sample inconsistently.
            SentrySDKLog.warning("Ignoring sampleRand \(sampleRand), because it is not in the range [0, 1).")
            self.sampleRand = nil
        } else {
            self.sampleRand = sampleRand
        }
    }

    func traceContextForEvent() -> [String: String] {
        [
            "span_id": spanId.sentrySpanIdString,
            "trace_id": traceId.sentryIdString
        ]
    }
}
// swiftlint:enable missing_docs
