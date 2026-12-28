@_spi(Private) import SentryTestUtils
@_spi(Private) @testable import Sentry
import _SentryPrivate
import XCTest

final class SentryOutgoingTraceTests: XCTestCase {

    private let options: Options = {
        let options = Options()
        options.dsn = TestConstants.dsnAsString(username: "SentryOutgoingTraceTests")
        options.releaseName = "app@1.0.0"
        options.environment = "test"
        return options
    }()

    func testCurrent_whenNoSpan_shouldUsePropagationContext() throws {
        // -- Arrange --
        let scope = Scope()
        let expectedHeader = scope.propagationContextTraceHeader

        // -- Act --
        let trace = SentryOutgoingTrace.current(scope: scope, options: options)

        // -- Assert --
        XCTAssertFalse(trace.isFromSpan)
        XCTAssertEqual(trace.traceHeader.value(), expectedHeader.value())
        let baggage = try XCTUnwrap(trace.baggage)
        XCTAssertEqual(baggage.traceId, scope.propagationContextTraceId)
        XCTAssertEqual(baggage.releaseName, "app@1.0.0")
        XCTAssertEqual(baggage.environment, "test")
    }

    func testCurrent_whenNoSpan_shouldNotPropagateSamplingFields() throws {
        // -- Arrange --
        let scope = Scope()

        // -- Act --
        let trace = SentryOutgoingTrace.current(scope: scope, options: options)

        // -- Assert --
        XCTAssertEqual(trace.traceHeader.sampled, .undecided)
        XCTAssertEqual(
            trace.traceHeader.value(),
            "\(scope.propagationContext.traceId.sentryIdString)-\(scope.propagationContext.spanId.sentrySpanIdString)"
        )
        let baggage = try XCTUnwrap(trace.baggage)
        XCTAssertNil(baggage.sampled)
        XCTAssertNil(baggage.sampleRand)
        XCTAssertNil(baggage.sampleRate)
    }

    func testCurrent_whenPropagationContextSampled_shouldPropagateSampledFlagAndSampleRand() throws {
        // -- Arrange --
        let scope = Scope()
        let traceId = SentryId()
        let spanId = SpanId()
        scope.setPropagationContext(traceId: traceId, spanId: spanId, sampled: true, sampleRand: 0.25)

        // -- Act --
        let trace = SentryOutgoingTrace.current(scope: scope, options: options)

        // -- Assert --
        XCTAssertFalse(trace.isFromSpan)
        XCTAssertEqual(
            trace.traceHeader.value(),
            "\(traceId.sentryIdString)-\(spanId.sentrySpanIdString)-1"
        )
        let baggage = try XCTUnwrap(trace.baggage)
        XCTAssertEqual(baggage.traceId, traceId)
        XCTAssertNil(baggage.sampled)
        XCTAssertEqual(baggage.sampleRand, "0.250000")
        let header = baggage.toHTTPHeader(withOriginalBaggage: nil)
        XCTAssertFalse(header.contains("sentry-sampled"), header)
        XCTAssertTrue(header.contains("sentry-sample_rand=0.250000"), header)
    }

    func testCurrent_whenPropagationContextNotSampled_shouldPropagateSampledFlagAndSampleRand() throws {
        // -- Arrange --
        let scope = Scope()
        let traceId = SentryId()
        let spanId = SpanId()
        scope.setPropagationContext(traceId: traceId, spanId: spanId, sampled: false, sampleRand: 0.75)

        // -- Act --
        let trace = SentryOutgoingTrace.current(scope: scope, options: options)

        // -- Assert --
        XCTAssertEqual(
            trace.traceHeader.value(),
            "\(traceId.sentryIdString)-\(spanId.sentrySpanIdString)-0"
        )
        let baggage = try XCTUnwrap(trace.baggage)
        XCTAssertNil(baggage.sampled)
        XCTAssertEqual(baggage.sampleRand, "0.750000")
    }

    func testCurrent_whenSampleRandOutOfRange_shouldIgnoreSampleRand() throws {
        // -- Arrange --
        let scope = Scope()
        scope.setPropagationContext(traceId: SentryId(), spanId: SpanId(), sampled: true, sampleRand: 1.0)

        // -- Act --
        let trace = SentryOutgoingTrace.current(scope: scope, options: options)

        // -- Assert --
        let baggage = try XCTUnwrap(trace.baggage)
        XCTAssertNil(baggage.sampleRand)
    }

    func testCurrent_whenTracerBoundToScope_shouldUseSpan() throws {
        // -- Arrange --
        let scope = Scope()
        let hub = SentryHubInternal(client: SentryClientInternal(options: options), andScope: scope)
        let tracer = SentryTracer(
            transactionContext: TransactionContext(name: "transaction", operation: "ui.load", sampled: .yes, sampleRate: nil, sampleRand: nil),
            hub: hub
        )
        scope.span = sentrySpan(from: tracer)

        // -- Act --
        let trace = SentryOutgoingTrace.current(scope: scope, options: options)

        // -- Assert --
        XCTAssertTrue(trace.isFromSpan)
        XCTAssertEqual(trace.traceHeader.value(), tracer.toTraceHeader().value())
        let baggage = try XCTUnwrap(trace.baggage)
        XCTAssertEqual(baggage.traceId, tracer.traceId)
        XCTAssertEqual(baggage.sampled, "true")
    }

    func testCurrent_whenChildSpanBoundToScope_shouldUseChildHeaderAndTracerBaggage() throws {
        // -- Arrange --
        let scope = Scope()
        let hub = SentryHubInternal(client: SentryClientInternal(options: options), andScope: scope)
        let tracer = SentryTracer(
            transactionContext: TransactionContext(name: "transaction", operation: "ui.load", sampled: .yes, sampleRate: nil, sampleRand: nil),
            hub: hub
        )
        let child = tracer.startChild(operation: "child")
        scope.span = child

        // -- Act --
        let trace = SentryOutgoingTrace.current(scope: scope, options: options)

        // -- Assert --
        XCTAssertTrue(trace.isFromSpan)
        XCTAssertEqual(trace.traceHeader.value(), child.toTraceHeader().value())
        XCTAssertEqual(trace.baggage?.traceId, tracer.traceId)
    }
}
