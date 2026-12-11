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

    /// Determines whether a trace should be continued based on the incoming baggage org ID
    /// and the SDK options.
    ///
    /// This method is intentionally not called from the Cocoa SDK's own production code because
    /// the Cocoa SDK is a mobile client SDK that does not receive incoming HTTP requests with
    /// trace headers. It is exposed as a public utility for:
    /// - Hybrid SDKs (React Native, Flutter, Capacitor) that handle inbound trace validation
    ///   in their JS/Dart layer and use the Cocoa SDK for options storage and outbound propagation
    /// - Any consumer that needs to validate incoming traces against org ID
    ///
    /// Decision matrix:
    /// | Baggage org | SDK org | strict=false | strict=true |
    /// |-------------|---------|-------------|-------------|
    /// | 1           | 1       | Continue    | Continue    |
    /// | None        | 1       | Continue    | New trace   |
    /// | 1           | None    | Continue    | New trace   |
    /// | None        | None    | Continue    | Continue    |
    /// | 1           | 2       | New trace   | New trace   |
    @_spi(Private) @objc public static func shouldContinueTrace(
        options: Options,
        baggageOrgId: String?
    ) -> Bool {
        let sdkOrgId = options.effectiveOrgId

        // Mismatched org IDs always reject regardless of strict mode
        if let sdkOrgId = sdkOrgId,
           let baggageOrgId = baggageOrgId,
           sdkOrgId != baggageOrgId {
            SentrySDKLog.debug(
                "Won't continue trace because org IDs don't match "
                    + "(incoming baggage: \(baggageOrgId), SDK options: \(sdkOrgId))"
            )
            return false
        }

        if options.strictTraceContinuation {
            // With strict continuation both must be present and match,
            // unless both are missing
            if sdkOrgId == nil && baggageOrgId == nil {
                return true
            }
            if sdkOrgId == nil || baggageOrgId == nil {
                SentrySDKLog.debug(
                    "Starting new trace because strict trace continuation is enabled "
                        + "but one org ID is missing (incoming baggage: "
                        + "\(baggageOrgId ?? "nil"), SDK: \(sdkOrgId ?? "nil"))"
                )
                return false
            }
        }

        return true
    }
}
// swiftlint:enable missing_docs
