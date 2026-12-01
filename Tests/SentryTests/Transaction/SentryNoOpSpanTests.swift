#if SWIFT_PACKAGE
#if !SDK_V10
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
#else
import Sentry
#endif
import _SentryPrivate
import XCTest

class SentryNoOpSpanTests: XCTestCase {

    func testIsOneInstance() {
        let first = SentryNoOpSpan.shared()
        let second = SentryNoOpSpan.shared()
        
        XCTAssertTrue(first === second)
    }
    
    func testStartChild_ReturnsSameInstance() {
        let sut = SentryNoOpSpan.shared()
        
        let child = sut.startChild(operation: "operation")
        XCTAssertNil(child.spanDescription)
        XCTAssertEqual("", child.operation)
        XCTAssertTrue(sut === child)
        
        let childWithDescription = sut.startChild(operation: "", description: "descr")
        
        XCTAssertTrue(sut === childWithDescription)
    }

    func testData_StaysNil() {
        let sut = SentryNoOpSpan.shared()
        XCTAssertNil(sut.data)
        sut.setData(value: "tet", key: "key")
        sut.removeData(key: "any")
        XCTAssertNil(sut.data)
    }
    
    func testTagsStayEmpty_ReturnsEmptyDict() {
        let sut = SentryNoOpSpan.shared()
        XCTAssertTrue(sut.tags.isEmpty)
        sut.setTag(value: "value", key: "key")
        sut.removeTag(key: "any")
        XCTAssertTrue(sut.tags.isEmpty)
    }
    
    func testIsAlwaysNotFinished() {
        let sut = SentryNoOpSpan.shared()
        
        XCTAssertFalse(sut.isFinished)
        sut.finish()
        sut.finish(status: SentrySpanStatus.aborted)
        XCTAssertFalse(sut.isFinished)
    }
    
    func testSerialize_ReturnsEmptyDict() {
        XCTAssertTrue(SentryNoOpSpan.shared().serialize().isEmpty)
    }
    
    func testToTraceHeader() {
        let actual = SentryNoOpSpan.shared().toTraceHeader()
        
        XCTAssertEqual(SentryId.empty, actual.traceId)
        XCTAssertEqual(SpanId.empty, actual.spanId)
        XCTAssertEqual(SentrySampleDecision.undecided, actual.sampled)
    }
    
    func testContext() {
        let actual = SentryNoOpSpan.shared()
        
        XCTAssertEqual(SentryId.empty, actual.traceId)
        XCTAssertEqual(SpanId.empty, actual.spanId)
        XCTAssertEqual(SentrySampleDecision.undecided, actual.sampled)
    }

    func testOrigin_whenShared_shouldBeManual() {
        // -- Act --
        let sut = SentryNoOpSpan.shared()

        // -- Assert --
        XCTAssertEqual(SentryTraceOriginManual, sut.origin)
    }

    func testSetters_whenPropertiesWritten_shouldKeepDefaults() {
        // -- Arrange --
        let sut = SentryNoOpSpan.shared()

        // -- Act --
        sut.traceId = SentryId()
        sut.spanId = SpanId()
        sut.parentSpanId = SpanId()
        sut.sampled = .yes
        sut.operation = "http.client"
        sut.origin = SentryTraceOriginAutoHttpNSURLSession
        sut.spanDescription = "GET https://sentry.io"
        sut.status = .ok
        sut.timestamp = Date()
        sut.startTimestamp = Date()
        sut.frames = [Frame()]

        // -- Assert --
        let shared = SentryNoOpSpan.shared()
        XCTAssertEqual(SentryId.empty, shared.traceId)
        XCTAssertEqual(SpanId.empty, shared.spanId)
        XCTAssertNil(shared.parentSpanId)
        XCTAssertEqual(SentrySampleDecision.undecided, shared.sampled)
        XCTAssertEqual("", shared.operation)
        XCTAssertEqual(SentryTraceOriginManual, shared.origin)
        XCTAssertNil(shared.spanDescription)
        XCTAssertEqual(SentrySpanStatus.undefined, shared.status)
        XCTAssertNil(shared.timestamp)
        XCTAssertNil(shared.startTimestamp)
        XCTAssertNil(shared.frames)
    }

}
