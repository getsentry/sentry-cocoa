import Foundation

/// Trace information sent in the `sentry-trace` HTTP header.
@objc(SentryTraceHeader)
public class TraceHeader: NSObject {
    private let traceIdValue: SentryId
    private let spanIdValue: SpanId
    private let sampledValue: SentrySampleDecision

    /// HTTP header field that carries a sentry trace header.
    public static let httpHeaderField = "sentry-trace"

    /// Trace ID.
    @objc public var traceId: SentryId { traceIdValue }

    /// Span ID.
    @objc public var spanId: SpanId { spanIdValue }

    /// The trace sample decision.
    @objc public var sampled: SentrySampleDecision { sampledValue }

    /// Creates a trace header.
    ///
    /// - Parameters:
    ///   - trace: The trace ID.
    ///   - spanId: The span ID.
    ///   - sampled: The decision made to sample the trace related to this header.
    @objc(initWithTraceId:spanId:sampled:)
    public init(trace: SentryId, spanId: SpanId, sampled: SentrySampleDecision) {
        traceIdValue = trace
        spanIdValue = spanId
        sampledValue = sampled
        super.init()
    }

    /// Returns the value to use in a request header.
    @discardableResult
    @objc public func value() -> String {
        let value = "\(traceId.sentryIdString)-\(spanId.sentrySpanIdString)"
        guard sampled != .undecided else {
            return value
        }
        return "\(value)-\(sampled == .yes ? 1 : 0)"
    }
}
