@testable import Sentry
import SentryTestUtils
import XCTest

final class SentryBrotliCompressionTests: XCTestCase {

    func testCompress_whenJSON_shouldRoundTripAndShrink() throws {
        // -- Arrange --
        let original = Data(String(repeating: #"{"level":"error","message":"Something went wrong"}"#, count: 1_000).utf8)

        // -- Act --
        let compressed = try SentryBrotliCompression.compress(original)

        // -- Assert --
        XCTAssertLessThan(compressed.count, original.count / 10)
        XCTAssertEqual(sentry_brotliDecompressedData(compressed), original)
    }

    func testCompress_whenEmpty_shouldReturnValidEmptyStream() throws {
        // -- Act --
        let compressed = try SentryBrotliCompression.compress(Data())

        // -- Assert --
        XCTAssertFalse(compressed.isEmpty)
        XCTAssertEqual(sentry_brotliDecompressedData(compressed), Data())
    }

    /// Incompressible input grows slightly, so the output doesn't fit a buffer of the input size.
    func testCompress_whenIncompressibleAndLargerThanOutputBuffer_shouldRoundTrip() throws {
        // -- Arrange --
        var generator = SystemRandomNumberGenerator()
        let original = Data((0..<300_000).map { _ in UInt8.random(in: .min ... .max, using: &generator) })

        // -- Act --
        let compressed = try SentryBrotliCompression.compress(original)

        // -- Assert --
        XCTAssertGreaterThan(compressed.count, original.count)
        XCTAssertEqual(sentry_brotliDecompressedData(compressed), original)
    }
}
