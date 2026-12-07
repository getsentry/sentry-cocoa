@testable import Sentry
import XCTest

final class TraceHeaderTests: XCTestCase {
    private let traceId = SentryId(uuidString: "12c2d058d58442709aa2eca08bf20986")
    private let spanId = SpanId(value: "b0e6f15b45c36b12")

    func testInit_whenValuesProvided_shouldRetainFields() {
        // -- Arrange --
        let sampled = SentrySampleDecision.yes

        // -- Act --
        let sut = TraceHeader(trace: traceId, spanId: spanId, sampled: sampled)

        // -- Assert --
        XCTAssertTrue(sut.traceId === traceId)
        XCTAssertTrue(sut.spanId === spanId)
        XCTAssertEqual(sut.sampled, sampled)
    }

    func testValue_whenSampledYes_shouldAppendOne() {
        // -- Arrange --
        let sut = TraceHeader(trace: traceId, spanId: spanId, sampled: .yes)

        // -- Act --
        let value = sut.value()

        // -- Assert --
        XCTAssertEqual(value, "12c2d058d58442709aa2eca08bf20986-b0e6f15b45c36b12-1")
    }

    func testValue_whenSampledNo_shouldAppendZero() {
        // -- Arrange --
        let sut = TraceHeader(trace: traceId, spanId: spanId, sampled: .no)

        // -- Act --
        let value = sut.value()

        // -- Assert --
        XCTAssertEqual(value, "12c2d058d58442709aa2eca08bf20986-b0e6f15b45c36b12-0")
    }

    func testValue_whenSampledUndecided_shouldOmitDecision() {
        // -- Arrange --
        let sut = TraceHeader(trace: traceId, spanId: spanId, sampled: .undecided)

        // -- Act --
        let value = sut.value()

        // -- Assert --
        XCTAssertEqual(value, "12c2d058d58442709aa2eca08bf20986-b0e6f15b45c36b12")
    }
}
