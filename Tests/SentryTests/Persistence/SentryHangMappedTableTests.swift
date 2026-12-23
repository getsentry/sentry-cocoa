#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import XCTest

final class SentryHangMappedTableTests: XCTestCase {
    private let collectionID = SentryHangPersistence.ID(rawValue: UUID())
    private let nodeLayout = SentryMmapHangPersistence.Node.fileLayout

    func testAppend_whenWriteSucceeds_shouldPublishTheRecordAfterWritingIt() throws {
        // -- Arrange --
        let directory = try makeMappedTestDirectory()
        let table = try SentryHangMappedTable(creating: directory, layout: nodeLayout, collectionID: collectionID, capacity: 2)

        // -- Act --
        let index = try table.append { file, offset in
            file.storeWord(0xCAFE, at: offset)
            XCTAssertEqual(table.count, 0)
            XCTAssertThrowsError(try table.committedOffset(at: 0))
        }

        // -- Assert --
        XCTAssertEqual(index, 0)
        XCTAssertEqual(table.count, 1)
        XCTAssertEqual(try table.committedOffset(at: index), 48)
        XCTAssertEqual(table.file.word(at: try table.committedOffset(at: index)), 0xCAFE)
        XCTAssertThrowsError(try table.committedOffset(at: -1))
        XCTAssertEqual(try table.append { $0.storeWord(0x42, at: $1) }, 1)
    }

    func testAppend_whenEverySlotIsCommitted_shouldReportCapacityExhaustion() throws {
        // -- Arrange --
        let directory = try makeMappedTestDirectory()
        let table = try SentryHangMappedTable(creating: directory, layout: nodeLayout, collectionID: collectionID, capacity: 1)
        _ = try table.append { $0.storeWord(0x42, at: $1) }

        // -- Act & Assert --
        XCTAssertThrowsError(try table.append { _, _ in XCTFail("The writer must not run when the table is full") }) {
            XCTAssertEqual($0 as? SentryHangPersistence.WriteError, .capacityExceeded)
        }
        XCTAssertEqual(table.file.word(at: try table.committedOffset(at: 0)), 0x42)
    }

    func testAppend_whenWriteThrows_shouldLeaveTheSlotUncommitted() throws {
        // -- Arrange --
        let directory = try makeMappedTestDirectory()
        let table = try SentryHangMappedTable(creating: directory, layout: nodeLayout, collectionID: collectionID, capacity: 1)
        let writeError = CocoaError(.fileWriteUnknown)

        // -- Act & Assert --
        XCTAssertThrowsError(try table.append { file, offset in
            file.storeWord(0xCAFE, at: offset)
            throw writeError
        }) {
            XCTAssertEqual($0 as? CocoaError, writeError)
        }
        XCTAssertEqual(table.count, 0)
        XCTAssertThrowsError(try table.committedOffset(at: 0))
        XCTAssertEqual(try table.append { $0.storeWord(0x42, at: $1) }, 0)
        XCTAssertEqual(table.file.word(at: try table.committedOffset(at: 0)), 0x42)
    }

    func testInit_whenStoredMagicVersionOrStrideDoesNotMatch_shouldRejectTheTable() throws {
        // -- Arrange --
        let wrongMagic = try writeNodeTable(header: mappedTestWords(0x0000_0001_5246_4853, 32, 2, 0))
        let wrongVersion = try writeNodeTable(header: mappedTestWords(0x0000_0002_444E_4853, 32, 2, 0))
        let wrongStride = try writeNodeTable(header: mappedTestWords(0x0000_0001_444E_4853, 16, 2, 0))

        // -- Act & Assert --
        for directory in [wrongMagic, wrongVersion, wrongStride] {
            XCTAssertThrowsError(try SentryHangMappedTable(reading: directory, layout: nodeLayout, collectionID: collectionID, maximumCapacity: 2)) {
                XCTAssertEqual($0 as? SentryHangMappedStorageError, .invalidLayout)
            }
        }
    }

    func testInit_whenStoredCapacityIsInvalid_shouldRejectTheTable() throws {
        // -- Arrange --
        let aboveLimit = try writeNodeTable(header: mappedTestWords(0x0000_0001_444E_4853, 32, 3, 0))
        let overflowsInt = try writeNodeTable(header: mappedTestWords(0x0000_0001_444E_4853, 32, UInt64.max, 0))

        // -- Act & Assert --
        for directory in [aboveLimit, overflowsInt] {
            XCTAssertThrowsError(try SentryHangMappedTable(reading: directory, layout: nodeLayout, collectionID: collectionID, maximumCapacity: 2)) {
                XCTAssertEqual($0 as? SentryHangMappedStorageError, .invalidLayout)
            }
        }
    }

    func testInit_whenCommittedCountExceedsCapacity_shouldRejectTheTable() throws {
        // -- Arrange --
        let directory = try writeNodeTable(header: mappedTestWords(0x0000_0001_444E_4853, 32, 2, 3))

        // -- Act & Assert --
        XCTAssertThrowsError(try SentryHangMappedTable(reading: directory, layout: nodeLayout, collectionID: collectionID, maximumCapacity: 2)) {
            XCTAssertEqual($0 as? SentryHangMappedStorageError, .invalidLayout)
        }
    }

    func testInit_whenFileSizeDoesNotMatchItsHeader_shouldRejectTheTable() throws {
        // -- Arrange --
        let tooShort = try writeNodeTable(header: mappedTestWords(0x0000_0001_444E_4853, 32, 2, 0), recordBytes: 32)
        let tooLong = try writeNodeTable(header: mappedTestWords(0x0000_0001_444E_4853, 32, 1, 0))

        // -- Act & Assert --
        for directory in [tooShort, tooLong] {
            XCTAssertThrowsError(try SentryHangMappedTable(reading: directory, layout: nodeLayout, collectionID: collectionID, maximumCapacity: 2)) {
                XCTAssertEqual($0 as? SentryHangMappedStorageError, .invalidLayout)
            }
        }
    }

    func testInit_whenRequestedCapacityWouldOverflowFileSize_shouldReportInvalidCapacity() throws {
        // -- Arrange --
        let directory = try makeMappedTestDirectory()

        // -- Act & Assert --
        let stringLayout = SentryMmapHangPersistence.Strings.tableLayout
        let invalidCapacities = [(stringLayout, -1), (nodeLayout, Int.max), (stringLayout, Int.max)]
        for (layout, capacity) in invalidCapacities {
            XCTAssertThrowsError(try SentryHangMappedTable(creating: directory, layout: layout, collectionID: collectionID, capacity: capacity)) {
                XCTAssertEqual($0 as? SentryHangMappedStorageError, .invalidCapacity)
            }
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    private func writeNodeTable(header: Data, recordBytes: Int = 64) throws -> URL {
        let directory = try makeMappedTestDirectory()
        let idBytes = withUnsafeBytes(of: collectionID.rawValue.uuid) { Data($0) }
        try (header + idBytes + Data(repeating: 0, count: recordBytes)).write(to: directory.appendingPathComponent("nodes.bin"))
        return directory
    }
}
