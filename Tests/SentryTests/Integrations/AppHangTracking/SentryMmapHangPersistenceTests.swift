#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import XCTest

final class SentryMmapHangPersistenceTests: XCTestCase {
    private typealias Records = SentryHangPersistence

    private let capacities = SentryHangPersistence.Capacities(images: 2, frames: 3, nodes: 3, stringBytes: 64)
    private let createdAt = Date(timeIntervalSince1970: 1_700_000_000)
    private var store: SentryDefaultHangCollectionStore!

    override func setUpWithError() throws {
        try super.setUpWithError()
        store = try makeMappedTestHangStore()
    }

    func testInit_whenCreatingTables_shouldExposeTheReservedRecordCapacities() throws {
        // -- Arrange --
        let collectionID = Records.ID(rawValue: UUID())
        let capacities = Records.Capacities(images: 1, frames: 2, nodes: 3, stringBytes: 64)

        // -- Act --
        let backend: any SentryHangPersistenceBackend = try SentryMmapHangPersistence(
            id: collectionID, createdAt: createdAt, capacities: capacities, store: store
        )

        // -- Assert --
        let reserved = backend.recordCapacities
        XCTAssertEqual([reserved.images, reserved.frames, reserved.nodes], [1, 2, 3])
    }

    func testRecordSample_whenExclusiveCountIsFull_shouldNotWrap() throws {
        // -- Arrange --
        let collectionID = Records.ID(rawValue: UUID())
        do {
            let backend = try SentryMmapHangPersistence(id: collectionID, createdAt: createdAt, capacities: capacities, store: store)
            let frameID = try backend.appendFrame(.init(instructionAddress: 0x1100, imageID: nil))
            let nodeID = try backend.appendNode(.init(parent: .root(threadID: 1), frameID: frameID))
            let directory = try XCTUnwrap(store.existingDirectory(for: collectionID))
            // Seed the terminal count at its limit before attempting another write.
            try writeWord(UInt64.max, at: 56, in: directory.appendingPathComponent("nodes.bin"))

            // -- Act --
            XCTAssertThrowsError(try backend.recordSample(endingAt: nodeID)) {
                XCTAssertEqual($0 as? Records.WriteError, .capacityExceeded)
            }
        }

        // -- Assert --
        let view = try SentryMmapHangPersistence.openReadView(id: collectionID, maximumCapacities: capacities, store: store)
        XCTAssertEqual(try view.node(at: 0).exclusiveSampleCount, UInt64.max)
    }

    func testAppendImage_whenCompletePathDoesNotFit_shouldNotPublishAnImage() throws {
        // -- Arrange --
        let collectionID = Records.ID(rawValue: UUID())
        let limits = Records.Capacities(images: 1, frames: 0, nodes: 0, stringBytes: 2)
        do {
            let backend = try SentryMmapHangPersistence(id: collectionID, createdAt: createdAt, capacities: limits, store: store)
            let image = Records.Image(path: "/é", debugUUID: nil, loadAddress: 0x1000, size: 0x1000, preferredLoadAddress: nil)

            // -- Act --
            XCTAssertThrowsError(try backend.appendImage(image)) {
                XCTAssertEqual($0 as? Records.WriteError, .capacityExceeded)
            }
        }

        // -- Assert --
        let view = try SentryMmapHangPersistence.openReadView(id: collectionID, maximumCapacities: limits, store: store)
        XCTAssertEqual(view.imageCount, 0)
    }

    func testInit_whenCapacitySizeOverflows_shouldRemoveOnlyTheNewDirectory() throws {
        // -- Arrange --
        let retainedID = Records.ID(rawValue: UUID())
        _ = try store.createDirectory(for: retainedID)
        let collectionID = Records.ID(rawValue: UUID())
        let invalidLimits = Records.Capacities(images: Int.max, frames: 1, nodes: 1, stringBytes: 1)

        // -- Act & Assert --
        XCTAssertThrowsError(try SentryMmapHangPersistence(id: collectionID, createdAt: createdAt, capacities: invalidLimits, store: store)) {
            XCTAssertEqual($0 as? SentryHangMappedStorageError, .invalidCapacity)
        }
        XCTAssertEqual(store.listCollectionIDs(), [retainedID])
    }

    func testInit_whenIDAlreadyExists_shouldLeaveTheExistingCollectionIntact() throws {
        // -- Arrange --
        let collectionID = try createCollectionWithOneSample()

        // -- Act & Assert --
        XCTAssertThrowsError(try SentryMmapHangPersistence(id: collectionID, createdAt: createdAt, capacities: capacities, store: store))
        let view = try SentryMmapHangPersistence.openReadView(id: collectionID, maximumCapacities: capacities, store: store)
        XCTAssertEqual(try view.node(at: 0).exclusiveSampleCount, 1)
    }

    func testOpenReadView_whenMetadataVersionIsUnsupported_shouldRejectTheCollection() throws {
        // -- Arrange --
        let collectionID = try createCollectionWithOneSample()
        let directory = try XCTUnwrap(store.existingDirectory(for: collectionID))
        try writeWord(UInt64.max, at: 0, in: directory.appendingPathComponent("metadata.bin"))

        // -- Act & Assert --
        XCTAssertThrowsError(try SentryMmapHangPersistence.openReadView(id: collectionID, maximumCapacities: capacities, store: store)) {
            XCTAssertEqual($0 as? SentryHangMappedStorageError, .unsupportedVersion)
        }
    }

    func testOpenReadView_whenARecordFileIsTruncated_shouldRejectTheCollection() throws {
        // -- Arrange --
        let collectionID = try createCollectionWithOneSample()
        let directory = try XCTUnwrap(store.existingDirectory(for: collectionID))
        let handle = try FileHandle(forWritingTo: directory.appendingPathComponent("nodes.bin"))
        try handle.truncate(atOffset: 32)
        try handle.close()

        // -- Act & Assert --
        XCTAssertThrowsError(try SentryMmapHangPersistence.openReadView(id: collectionID, maximumCapacities: capacities, store: store)) {
            XCTAssertEqual($0 as? SentryHangMappedStorageError, .invalidLayout)
        }
    }

    func testOpenReadView_whenCommittedCountExceedsCapacity_shouldRejectTheCollection() throws {
        // -- Arrange --
        let collectionID = try createCollectionWithOneSample()
        let directory = try XCTUnwrap(store.existingDirectory(for: collectionID))
        try writeWord(4, at: 24, in: directory.appendingPathComponent("nodes.bin"))

        // -- Act & Assert --
        XCTAssertThrowsError(try SentryMmapHangPersistence.openReadView(id: collectionID, maximumCapacities: capacities, store: store)) {
            XCTAssertEqual($0 as? SentryHangMappedStorageError, .invalidLayout)
        }
    }

    func testOpenReadView_whenImageReferencesUncommittedStringBytes_shouldRejectTheCollection() throws {
        // -- Arrange --
        let collectionID = try createCollectionWithOneSample()
        let directory = try XCTUnwrap(store.existingDirectory(for: collectionID))
        try writeWord(32, at: 32, in: directory.appendingPathComponent("images.bin"))

        // -- Act & Assert --
        XCTAssertThrowsError(try SentryMmapHangPersistence.openReadView(id: collectionID, maximumCapacities: capacities, store: store)) {
            XCTAssertEqual($0 as? SentryHangMappedStorageError, .invalidLayout)
        }
    }

    func testOpenReadView_whenTrailingRecordIsNotCommitted_shouldIgnoreIt() throws {
        // -- Arrange --
        let collectionID = try createCollectionWithOneSample()
        let directory = try XCTUnwrap(store.existingDirectory(for: collectionID))
        // Simulate an interrupted append that wrote to a new slot without publishing the count.
        try writeWord(99, at: 64, in: directory.appendingPathComponent("nodes.bin"))

        // -- Act --
        let view = try SentryMmapHangPersistence.openReadView(id: collectionID, maximumCapacities: capacities, store: store)

        // -- Assert --
        XCTAssertEqual(view.nodeCount, 1)
        XCTAssertEqual(try view.node(at: 0).exclusiveSampleCount, 1)
        XCTAssertThrowsError(try view.node(at: 1))
    }

    func testReadView_whenDirectoryIsRemoved_shouldKeepItsMappingsAlive() throws {
        // -- Arrange --
        let collectionID = try createCollectionWithOneSample()
        let view = try SentryMmapHangPersistence.openReadView(id: collectionID, maximumCapacities: capacities, store: store)

        // -- Act --
        store.removeDirectory(for: collectionID)

        // -- Assert --
        XCTAssertTrue(store.listCollectionIDs().isEmpty)
        XCTAssertEqual(try view.node(at: 0).exclusiveSampleCount, 1)
    }

    private func createCollectionWithOneSample() throws -> Records.ID {
        let collectionID = Records.ID(rawValue: UUID())
        let backend = try SentryMmapHangPersistence(id: collectionID, createdAt: createdAt, capacities: capacities, store: store)
        let image = Records.Image(path: "/TestApp", debugUUID: nil, loadAddress: 0x1000, size: 0x1000, preferredLoadAddress: nil)
        let imageID = try backend.appendImage(image)
        let frameID = try backend.appendFrame(.init(instructionAddress: 0x1100, imageID: imageID))
        let nodeID = try backend.appendNode(.init(parent: .root(threadID: 1), frameID: frameID))
        try backend.recordSample(endingAt: nodeID)
        return collectionID
    }

    private func writeWord(_ word: UInt64, at offset: UInt64, in file: URL) throws {
        let handle = try FileHandle(forWritingTo: file)
        try handle.seek(toOffset: offset)
        try withUnsafeBytes(of: word.littleEndian) { try handle.write(contentsOf: $0) }
        try handle.close()
    }
}
