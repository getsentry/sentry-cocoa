#if SWIFT_PACKAGE
@testable import SentrySwift
#else
@testable import Sentry
#endif
import XCTest

final class SentryMappedBytesTests: XCTestCase {
    func testPublishCounter_whenUpdated_shouldExposeTheNewValueToAReadOnlyMapping() throws {
        // -- Arrange --
        let file = try makeMappedTestDirectory().appendingPathComponent("counter.bin")
        let writer = try SentryMappedBytes(creating: file, byteCount: 16)
        let reader = try SentryMappedBytes(reading: file, minimumByteCount: 16, maximumByteCount: 16)
        writer.publishCounter(1, at: 8)

        // -- Act --
        writer.publishCounter(0xFEDC_BA98_7654_3210, at: 8)

        // -- Assert --
        XCTAssertEqual(reader.counter(at: 0), 0)
        XCTAssertEqual(reader.counter(at: 8), 0xFEDC_BA98_7654_3210)
    }
}
