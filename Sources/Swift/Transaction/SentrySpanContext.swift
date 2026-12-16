#if hasFeature(CheckImplementationOnly)
@_implementationOnly import _SentryPrivate
#else
internal import _SentryPrivate
#endif
import Foundation

/// Context of a span that the SDK uses to start a trace.
///
/// The Objective-C name is `SentrySpanContext`.
@objc(SentrySpanContext)
open class SpanContext: NSObject {

    /// Determines which trace the span belongs to.
    @objc open private(set) var traceId: SentryId

    /// Span id.
    @objc open private(set) var spanId: SpanId

    /// Id of a parent span.
    @objc open private(set) var parentSpanId: SpanId?

    /// If trace is sampled.
    @objc open private(set) var sampled: SentrySampleDecision

    /// Short code identifying the type of operation the span is measuring.
    @objc open private(set) var operation: String

    /// Longer description of the span's operation, which uniquely identifies the span but is
    /// consistent across instances of the span.
    @objc open private(set) var spanDescription: String?

    /// The origin of the span indicates what created the span.
    ///
    /// Gets set by the SDK. It is not expected to be set manually by users. Although the protocol
    /// allows this value to be optional, we make it nonnullable as we always send the value.
    ///
    /// See [the trace origin documentation](https://develop.sentry.dev/sdk/performance/trace-origin).
    @objc open var origin: String

    // These stay designated. `TransactionContext` overrides each one, and calls two of them with
    // `super.init`. Swift can only override a designated initializer, and `super.init` can only
    // call one. Each initializer stores the same fields as the old Objective-C chain, which ended
    // in `SentryTraceOriginManual`.

    /// Creates a span context from an operation code.
    ///
    /// `traceId` and `spanId` are created randomly. `sampled` is `undecided`.
    @objc(initWithOperation:)
    public init(operation: String) {
        self.traceId = SentryId()
        self.spanId = SpanId()
        self.parentSpanId = nil
        self.sampled = .undecided
        self.operation = operation
        self.spanDescription = nil
        self.origin = SentryTraceOriginManual
        super.init()
        logCreated()
    }

    /// Creates a span context from an operation code and a sampling decision.
    ///
    /// `traceId` and `spanId` are created randomly.
    ///
    /// - Parameters:
    ///   - operation: The operation this span is measuring.
    ///   - sampled: Determines whether the trace should be sampled.
    @objc(initWithOperation:sampled:)
    public init(operation: String, sampled: SentrySampleDecision) {
        self.traceId = SentryId()
        self.spanId = SpanId()
        self.parentSpanId = nil
        self.sampled = sampled
        self.operation = operation
        self.spanDescription = nil
        self.origin = SentryTraceOriginManual
        super.init()
        logCreated()
    }

    /// Creates a span context for an existing trace.
    ///
    /// - Parameters:
    ///   - trace: Determines which trace the span belongs to.
    ///   - spanId: The span id.
    ///   - parentId: Id of a parent span.
    ///   - operation: The operation this span is measuring.
    ///   - sampled: Determines whether the trace should be sampled.
    @objc(initWithTraceId:spanId:parentId:operation:sampled:)
    public init(
        trace: SentryId,
        spanId: SpanId,
        parentId: SpanId?,
        operation: String,
        sampled: SentrySampleDecision
    ) {
        self.traceId = trace
        self.spanId = spanId
        self.parentSpanId = parentId
        self.sampled = sampled
        self.operation = operation
        self.spanDescription = nil
        self.origin = SentryTraceOriginManual
        super.init()
        logCreated()
    }

    /// Creates a span context for an existing trace with a span description.
    ///
    /// - Parameters:
    ///   - trace: Determines which trace the span belongs to.
    ///   - spanId: The span id.
    ///   - parentId: Id of a parent span.
    ///   - operation: The operation this span is measuring.
    ///   - spanDescription: The span description.
    ///   - sampled: Determines whether the trace should be sampled.
    @objc(initWithTraceId:spanId:parentId:operation:spanDescription:sampled:)
    public init(
        trace: SentryId,
        spanId: SpanId,
        parentId: SpanId?,
        operation: String,
        spanDescription: String?,
        sampled: SentrySampleDecision
    ) {
        self.traceId = trace
        self.spanId = spanId
        self.parentSpanId = parentId
        self.sampled = sampled
        self.operation = operation
        self.spanDescription = spanDescription
        self.origin = SentryTraceOriginManual
        super.init()
        logCreated()
    }

    /// Creates a span context with an SDK-defined origin.
    ///
    /// `traceId` and `spanId` are created randomly. The parent span id and description stay unset.
    convenience init(operation: String, origin: String, sampled: SentrySampleDecision) {
        self.init(
            trace: SentryId(),
            spanId: SpanId(),
            parentId: nil,
            operation: operation,
            spanDescription: nil,
            origin: origin,
            sampled: sampled
        )
    }

    init(
        trace: SentryId,
        spanId: SpanId,
        parentId: SpanId?,
        operation: String,
        spanDescription: String?,
        origin: String,
        sampled: SentrySampleDecision
    ) {
        self.traceId = trace
        self.spanId = spanId
        self.parentSpanId = parentId
        self.sampled = sampled
        self.operation = operation
        self.spanDescription = spanDescription
        self.origin = origin
        super.init()
        logCreated()
    }

    // Do not declare `init()`. `SentrySpanContext` used `SENTRY_NO_INIT`.
    // Leaving `init()` undeclared makes the generated header mark both `-init`
    // and `+new` unavailable. A `required` declaration leaves `NSObject`'s
    // `+new` callable.

    /// SDK-internal dictionary serialization.
    ///
    /// This stays a method. Conforming to `SentrySerializable` or `SentryInternalSerializable`
    /// would require `init()`.
    @objc func serialize() -> [String: Any] {
        // `SentrySpanTypeTrace` is a static constant in a private header, so Swift cannot see it.
        var dictionary: [String: Any] = [
            "type": "trace",
            "span_id": spanId.sentrySpanIdString,
            "trace_id": traceId.sentryIdString,
            "op": operation,
            "origin": origin
        ]

        if let sampled = serializedSampleDecision(sampled) {
            dictionary["sampled"] = sampled
        }
        if let spanDescription {
            dictionary["description"] = spanDescription
        }
        if let parentSpanId {
            dictionary["parent_span_id"] = parentSpanId.sentrySpanIdString
        }
        return dictionary
    }

    private func logCreated() {
        if let parentSpanId {
            SentrySDKLog.debug(
                "Created span context with trace ID \(traceId.sentryIdString); span ID \(spanId.sentrySpanIdString); parent span ID \(parentSpanId.sentrySpanIdString); operation \(operation)"
            )
        } else {
            SentrySDKLog.debug(
                "Created root span context with trace ID \(traceId.sentryIdString); span ID \(spanId.sentrySpanIdString); operation \(operation)"
            )
        }
    }
}

private func serializedSampleDecision(_ decision: SentrySampleDecision) -> NSNumber? {
    switch decision {
    case .undecided:
        return nil
    case .yes:
        return NSNumber(value: true)
    case .no:
        return NSNumber(value: false)
    @unknown default:
        return nil
    }
}
