#if SWIFT_PACKAGE
@testable import SentrySwift
#else
@testable import Sentry
#endif
import XCTest

final class SentryMappedFileTests: XCTestCase {
    func testInit_whenCreating_shouldMapTheFullFileAndMakeWritesVisibleOnReopening() throws {
        // -- Arrange --
        let file = try makeMappedTestDirectory().appendingPathComponent("mapped.bin")
        let byteCount = 8_201

        // -- Act --
        do {
            let writer = try SentryMappedFile(creating: file, byteCount: byteCount)
            writer.address.storeBytes(of: UInt8(0x10), as: UInt8.self)
            writer.address.storeBytes(of: UInt8(0xEF), toByteOffset: byteCount - 1, as: UInt8.self)
        }
        let reader = try SentryMappedFile(reading: file, minimumByteCount: byteCount, maximumByteCount: byteCount)

        // -- Assert --
        XCTAssertEqual(reader.byteCount, byteCount)
        XCTAssertEqual(reader.address.load(as: UInt8.self), 0x10)
        XCTAssertEqual(reader.address.load(fromByteOffset: byteCount - 1, as: UInt8.self), 0xEF)
    }

    func testInit_whenUpdating_shouldPreserveSizeAndUntouchedBytes() throws {
        // -- Arrange --
        let file = try makeMappedTestDirectory().appendingPathComponent("mapped.bin")
        try Data([0xAA, 0xBB]).write(to: file)

        // -- Act --
        do {
            let writer = try SentryMappedFile(updating: file, minimumByteCount: 2, maximumByteCount: 2)
            writer.address.storeBytes(of: UInt8(0xCC), toByteOffset: 1, as: UInt8.self)
        }

        // -- Assert --
        XCTAssertEqual(try Data(contentsOf: file), Data([0xAA, 0xCC]))
    }

    func testInit_whenCreatingAnExistingFile_shouldNotTruncateIt() throws {
        // -- Arrange --
        let file = try makeMappedTestDirectory().appendingPathComponent("mapped.bin")
        let original = Data([0xAA, 0xBB])
        try original.write(to: file)

        // -- Act & Assert --
        XCTAssertThrowsError(try SentryMappedFile(creating: file, byteCount: 128)) {
            XCTAssertEqual(($0 as? POSIXError)?.code, .EEXIST)
        }
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testInit_whenCreatingWithZeroSize_shouldNotCreateAFile() throws {
        // -- Arrange --
        let file = try makeMappedTestDirectory().appendingPathComponent("mapped.bin")

        // -- Act & Assert --
        XCTAssertThrowsError(try SentryMappedFile(creating: file, byteCount: 0)) {
            XCTAssertEqual($0 as? SentryMappedFile.MappingError, .invalidSizeOrFileType)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testInit_whenReadingOutsideSizeBounds_shouldRejectTheFile() throws {
        // -- Arrange --
        let file = try makeMappedTestDirectory().appendingPathComponent("mapped.bin")
        try Data([0xAA, 0xBB]).write(to: file)

        // -- Act & Assert --
        XCTAssertThrowsError(try SentryMappedFile(reading: file, minimumByteCount: 3, maximumByteCount: 4)) {
            XCTAssertEqual($0 as? SentryMappedFile.MappingError, .invalidSizeOrFileType)
        }
        XCTAssertThrowsError(try SentryMappedFile(reading: file, minimumByteCount: 1, maximumByteCount: 1)) {
            XCTAssertEqual($0 as? SentryMappedFile.MappingError, .invalidSizeOrFileType)
        }
    }

    func testInit_whenOpeningASymlink_shouldNotOpenItsTarget() throws {
        // -- Arrange --
        let directory = try makeMappedTestDirectory()
        let file = directory.appendingPathComponent("mapped.bin")
        let link = directory.appendingPathComponent("link.bin")
        try Data([0xAA]).write(to: file)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)

        // -- Act & Assert --
        XCTAssertThrowsError(try SentryMappedFile(reading: link, minimumByteCount: 1, maximumByteCount: 1))
        XCTAssertThrowsError(try SentryMappedFile(updating: link, minimumByteCount: 1, maximumByteCount: 1))
    }

    func testInit_whenReadingADirectory_shouldRejectItBeforeMapping() throws {
        // -- Arrange --
        let directory = try makeMappedTestDirectory()

        // -- Act & Assert --
        XCTAssertThrowsError(try SentryMappedFile(reading: directory, minimumByteCount: 1, maximumByteCount: Int.max)) {
            XCTAssertEqual($0 as? SentryMappedFile.MappingError, .invalidSizeOrFileType)
        }
    }
}
