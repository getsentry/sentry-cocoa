// swiftlint:disable missing_docs
#if hasFeature(CheckImplementationOnly)
@_implementationOnly import _SentryPrivate
#else
internal import _SentryPrivate
#endif

/// The trace the SDK continues when no span is bound to the scope.
///
/// Events, logs, and outgoing requests captured without an active span use this trace, so they
/// stay connected to each other. Read it from ``Scope/propagationContext``.
@objc public final class SentryPropagationContext: NSObject {
    /// The id of the trace.
    @objc public let traceId: SentryId

    /// The id of the span that acts as the parent of data captured without an active span.
    @objc public let spanId: SpanId

    @_spi(Private) @objc public var traceHeader: TraceHeader {
        TraceHeader(trace: traceId, spanId: spanId, sampled: .no)
    }

    override init() {
        self.traceId = SentryId()
        self.spanId = SpanId()
    }

    init(traceId: SentryId, spanId: SpanId) {
        self.traceId = traceId
        self.spanId = spanId
    }

    func traceContextForEvent() -> [String: String] {
        [
            "span_id": spanId.sentrySpanIdString,
            "trace_id": traceId.sentryIdString
        ]
    }
}
// swiftlint:enable missing_docs
