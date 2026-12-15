#if SWIFT_PACKAGE
@testable import SentrySwift
#else
@testable import Sentry
#endif
import XCTest

final class SentryMappedBytesTests: XCTestCase {
    func testStoreWord_whenWrittenAtAnOffset_shouldUseLittleEndianBytes() throws {
        // -- Arrange --
        let file = try makeMappedTestDirectory().appendingPathComponent("word.bin")
        let writer = try SentryMappedBytes(creating: file, byteCount: 16)

        // -- Act --
        writer.storeWord(0x0123_4567_89AB_CDEF, at: 8)
        let reader = try SentryMappedBytes(reading: file, minimumByteCount: 16, maximumByteCount: 16)

        // -- Assert --
        XCTAssertEqual(reader.byteCount, 16)
        XCTAssertEqual(reader.word(at: 8), 0x0123_4567_89AB_CDEF)
        XCTAssertEqual(try Data(contentsOf: file), Data([0, 0, 0, 0, 0, 0, 0, 0, 0xEF, 0xCD, 0xAB, 0x89, 0x67, 0x45, 0x23, 0x01]))
    }

    func testPublishCounter_whenUpdated_shouldExposeTheWholeWordToAReadOnlyMapping() throws {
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
        XCTAssertEqual(reader.withBytes(at: 8, count: 8) { Data($0) }, Data([0x10, 0x32, 0x54, 0x76, 0x98, 0xBA, 0xDC, 0xFE]))
    }

    func testStoreUUID_whenWrittenAtAnOffset_shouldPreserveItsRawByteOrder() throws {
        // -- Arrange --
        let file = try makeMappedTestDirectory().appendingPathComponent("uuid.bin")
        let mapped = try SentryMappedBytes(creating: file, byteCount: 24)
        let uuid = try XCTUnwrap(UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEFF"))

        // -- Act --
        mapped.storeUUID(uuid, at: 8)

        // -- Assert --
        XCTAssertEqual(mapped.uuid(at: 8), uuid)
        XCTAssertEqual(mapped.withBytes(at: 8, count: 16) { Data($0) }, Data([0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88, 0x99, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF]))
    }

    func testWithBytes_whenReadingARange_shouldExposeOnlyTheRequestedBytes() throws {
        // -- Arrange --
        let file = try makeMappedTestDirectory().appendingPathComponent("bytes.bin")
        let mapped = try SentryMappedBytes(creating: file, byteCount: 4)
        Data([0xAA, 0xBB]).withUnsafeBytes { mapped.storeBytes($0, at: 1) }
        Data().withUnsafeBytes { mapped.storeBytes($0, at: 4) }

        // -- Act --
        let bytes = mapped.withBytes(at: 1, count: 2) { Data($0) }
        let empty = mapped.withBytes(at: 4, count: 0) { Data($0) }

        // -- Assert --
        XCTAssertEqual(bytes, Data([0xAA, 0xBB]))
        XCTAssertTrue(empty.isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), Data([0, 0xAA, 0xBB, 0]))
    }
}
