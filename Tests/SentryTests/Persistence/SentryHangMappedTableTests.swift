#if SWIFT_PACKAGE
@testable import SentrySwift
#else
@testable import Sentry
#endif
import XCTest

final class SentryHangMappedTableTests: XCTestCase {
    func testNextIndex_whenSlotsAreReserved_shouldExposeOnlyPublishedRecords() throws {
        // -- Arrange --
        let directory = try makeMappedTestDirectory()
        let table = try SentryHangMappedTable(creating: directory, layout: .nodes, capacity: 2)
        let index = try table.nextIndex()
        let offset = table.offset(at: index)
        table.file.storeWord(0xCAFE, at: offset)
        XCTAssertEqual(index, 0)
        XCTAssertThrowsError(try table.committedOffset(at: index))

        // -- Act --
        table.publishCount(1)

        // -- Assert --
        XCTAssertEqual(table.count, 1)
        XCTAssertEqual(try table.committedOffset(at: index), 32)
        XCTAssertEqual(table.file.word(at: try table.committedOffset(at: index)), 0xCAFE)
        XCTAssertThrowsError(try table.committedOffset(at: -1))
        XCTAssertEqual(try table.nextIndex(), 1)
    }

    func testNextIndex_whenEverySlotIsCommitted_shouldReportCapacityExhaustion() throws {
        // -- Arrange --
        let directory = try makeMappedTestDirectory()
        let table = try SentryHangMappedTable(creating: directory, layout: .strings, capacity: 1)
        Data([0x42]).withUnsafeBytes { table.file.storeBytes($0, at: table.offset(at: 0)) }
        table.publishCount(1)

        // -- Act & Assert --
        XCTAssertThrowsError(try table.nextIndex()) {
            XCTAssertEqual($0 as? SentryHangPersistence.WriteError, .capacityExceeded)
        }
        XCTAssertEqual(table.file.withBytes(at: try table.committedOffset(at: 0), count: 1) { Data($0) }, Data([0x42]))
    }

    func testInit_whenStoredKindOrStrideDoesNotMatch_shouldRejectTheTable() throws {
        // -- Arrange --
        let wrongKind = try writeNodeTable(header: mappedTestWords(2, 32, 2, 0))
        let wrongStride = try writeNodeTable(header: mappedTestWords(3, 16, 2, 0))

        // -- Act & Assert --
        for directory in [wrongKind, wrongStride] {
            XCTAssertThrowsError(try SentryHangMappedTable(reading: directory, layout: .nodes, maximumCapacity: 2)) {
                XCTAssertEqual($0 as? SentryHangMappedStorageError, .invalidLayout)
            }
        }
    }

    func testInit_whenStoredCapacityIsInvalid_shouldRejectTheTable() throws {
        // -- Arrange --
        let aboveLimit = try writeNodeTable(header: mappedTestWords(3, 32, 3, 0))
        let overflowsInt = try writeNodeTable(header: mappedTestWords(3, 32, UInt64.max, 0))

        // -- Act & Assert --
        for directory in [aboveLimit, overflowsInt] {
            XCTAssertThrowsError(try SentryHangMappedTable(reading: directory, layout: .nodes, maximumCapacity: 2)) {
                XCTAssertEqual($0 as? SentryHangMappedStorageError, .invalidLayout)
            }
        }
    }

    func testInit_whenCommittedCountExceedsCapacity_shouldRejectTheTable() throws {
        // -- Arrange --
        let directory = try writeNodeTable(header: mappedTestWords(3, 32, 2, 3))

        // -- Act & Assert --
        XCTAssertThrowsError(try SentryHangMappedTable(reading: directory, layout: .nodes, maximumCapacity: 2)) {
            XCTAssertEqual($0 as? SentryHangMappedStorageError, .invalidLayout)
        }
    }

    func testInit_whenFileSizeDoesNotMatchItsHeader_shouldRejectTheTable() throws {
        // -- Arrange --
        let tooShort = try writeNodeTable(header: mappedTestWords(3, 32, 2, 0), recordBytes: 32)
        let tooLong = try writeNodeTable(header: mappedTestWords(3, 32, 1, 0))

        // -- Act & Assert --
        for directory in [tooShort, tooLong] {
            XCTAssertThrowsError(try SentryHangMappedTable(reading: directory, layout: .nodes, maximumCapacity: 2)) {
                XCTAssertEqual($0 as? SentryHangMappedStorageError, .invalidLayout)
            }
        }
    }

    func testInit_whenRequestedCapacityWouldOverflowFileSize_shouldReportInvalidCapacity() throws {
        // -- Arrange --
        let directory = try makeMappedTestDirectory()

        // -- Act & Assert --
        let invalidCapacities: [(SentryHangMappedTable.Layout, Int)] = [(.strings, -1), (.nodes, Int.max), (.strings, Int.max)]
        for (layout, capacity) in invalidCapacities {
            XCTAssertThrowsError(try SentryHangMappedTable(creating: directory, layout: layout, capacity: capacity)) {
                XCTAssertEqual($0 as? SentryHangMappedStorageError, .invalidCapacity)
            }
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    private func writeNodeTable(header: Data, recordBytes: Int = 64) throws -> URL {
        let directory = try makeMappedTestDirectory()
        try (header + Data(repeating: 0, count: recordBytes)).write(to: directory.appendingPathComponent("nodes.bin"))
        return directory
    }
}
