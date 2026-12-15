#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import XCTest

final class SentryMmapHangPersistenceTests: XCTestCase {
    private typealias Records = SentryHangPersistence
    private static let defaultSDKVersion = "1.2.3"

    private let capacities = SentryHangPersistence.Capacities(images: 2, frames: 3, nodes: 3, stringBytes: 64)
    private let createdAt = Date(timeIntervalSince1970: 1_700_000_000)
    private var store: SentryDefaultHangCollectionStore!

    override func setUpWithError() throws {
        try super.setUpWithError()
        store = try makeMappedTestHangStore()
    }

    func testOpenReadView_whenWriterIsReleased_shouldRecoverRecordedStacks() throws {
        // -- Arrange --
        let collectionID = Records.ID(rawValue: UUID())
        let image = Records.Image(path: "/Tést.app", debugUUID: UUID(), loadAddress: 0x1000, size: 0x2000, preferredLoadAddress: 0)
        let secondImage = Records.Image(path: "/Other", debugUUID: nil, loadAddress: 0x3000, size: 0x1000, preferredLoadAddress: nil)
        do {
            let backend = try SentryMmapHangPersistence(
                id: collectionID, createdAt: createdAt, sdkVersion: Self.defaultSDKVersion, capacities: capacities, store: store
            )
            let manager = SentryHangCollectionManager(backend: backend)
            let stack: [Records.CapturedFrame] = [
                .init(instructionAddress: 0x1100, image: image),
                .init(instructionAddress: 0x1200, image: nil)
            ]
            try manager.recordStack(stack, forThread: 8)
            try manager.recordStack(stack, forThread: 8)
            try manager.recordStack([.init(instructionAddress: 0x3100, image: secondImage)], forThread: UInt64.max)
        }

        // -- Act --
        let view = try SentryMmapHangPersistence.openReadView(id: collectionID, maximumCapacities: capacities, store: store)

        // -- Assert --
        XCTAssertEqual(store.listCollectionIDs(), [collectionID])
        XCTAssertEqual(view.createdAt, createdAt)
        XCTAssertEqual(view.imageCount, 2)
        XCTAssertEqual(view.frameCount, 3)
        XCTAssertEqual(view.nodeCount, 3)
        XCTAssertEqual(try view.image(at: 0), image)
        XCTAssertEqual(try view.image(at: 1), secondImage)
        XCTAssertEqual(try view.frame(at: 0), .init(instructionAddress: 0x1100, imageID: .init(rawValue: 0)))
        XCTAssertEqual(try view.frame(at: 1), .init(instructionAddress: 0x1200, imageID: nil))
        XCTAssertEqual(try view.frame(at: 2), .init(instructionAddress: 0x3100, imageID: .init(rawValue: 1)))
        let nodes = try (0..<view.nodeCount).map(view.node(at:))
        XCTAssertEqual(nodes.map(\.identity), [
            .init(parent: .root(threadID: 8), frameID: .init(rawValue: 0)),
            .init(parent: .node(.init(rawValue: 0)), frameID: .init(rawValue: 1)),
            .init(parent: .root(threadID: UInt64.max), frameID: .init(rawValue: 2))
        ])
        XCTAssertEqual(nodes.map(\.exclusiveSampleCount), [0, 2, 1])
    }

    func testRecordStack_whenNodeCapacityRunsOut_shouldReopenWithoutAPartialCount() throws {
        // -- Arrange --
        let collectionID = Records.ID(rawValue: UUID())
        let limits = Records.Capacities(images: 0, frames: 3, nodes: 2, stringBytes: 0)
        let root = Records.CapturedFrame(instructionAddress: 0x1100, image: nil)
        do {
            let backend = try SentryMmapHangPersistence(
                id: collectionID, createdAt: createdAt, sdkVersion: Self.defaultSDKVersion, capacities: limits, store: store
            )
            let manager = SentryHangCollectionManager(backend: backend)
            try manager.recordStack([root], forThread: 1)

            // -- Act --
            let longerStack: [Records.CapturedFrame] = [root, .init(instructionAddress: 0x1200, image: nil), .init(instructionAddress: 0x1300, image: nil)]
            XCTAssertThrowsError(try manager.recordStack(longerStack, forThread: 1)) {
                XCTAssertEqual($0 as? Records.WriteError, .capacityExceeded)
            }
        }
        let view = try SentryMmapHangPersistence.openReadView(id: collectionID, maximumCapacities: limits, store: store)

        // -- Assert --
        XCTAssertEqual(view.nodeCount, 2)
        XCTAssertEqual(try view.node(at: 0).exclusiveSampleCount, 1)
        XCTAssertEqual(try view.node(at: 1).exclusiveSampleCount, 0)
    }

    func testRecordSample_whenExclusiveCountIsFull_shouldNotWrap() throws {
        // -- Arrange --
        let collectionID = Records.ID(rawValue: UUID())
        do {
            let backend = try SentryMmapHangPersistence(
                id: collectionID, createdAt: createdAt, sdkVersion: Self.defaultSDKVersion, capacities: capacities, store: store
            )
            let frameID = try backend.appendFrame(.init(instructionAddress: 0x1100, imageID: nil))
            let nodeID = try backend.appendNode(.init(parent: .root(threadID: 1), frameID: frameID))
            let directory = try XCTUnwrap(store.existingDirectory(for: collectionID))
            // Seed the terminal count at its limit before attempting another write.
            try writeWord(UInt64.max, at: 72, in: directory.appendingPathComponent("nodes.bin"))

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
            let backend = try SentryMmapHangPersistence(
                id: collectionID, createdAt: createdAt, sdkVersion: Self.defaultSDKVersion, capacities: limits, store: store
            )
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

    func testAppendImage_whenImageTableIsFull_shouldNotAppendThePath() throws {
        // -- Arrange --
        let collectionID = Records.ID(rawValue: UUID())
        let limits = Records.Capacities(images: 1, frames: 0, nodes: 0, stringBytes: 8)
        do {
            let backend = try SentryMmapHangPersistence(
                id: collectionID, createdAt: createdAt, sdkVersion: Self.defaultSDKVersion, capacities: limits, store: store
            )
            _ = try backend.appendImage(.init(path: "/a", debugUUID: nil, loadAddress: 0x1000, size: 0x1000, preferredLoadAddress: nil))
            let secondImage = Records.Image(path: "/b", debugUUID: nil, loadAddress: 0x2000, size: 0x1000, preferredLoadAddress: nil)

            // -- Act & Assert --
            XCTAssertThrowsError(try backend.appendImage(secondImage)) {
                XCTAssertEqual($0 as? Records.WriteError, .capacityExceeded)
            }
        }
        let directory = try XCTUnwrap(store.existingDirectory(for: collectionID))
        let strings = try SentryHangMappedTable(
            reading: directory, layout: SentryMmapHangPersistence.Strings.tableLayout, collectionID: collectionID, maximumCapacity: 8
        )
        XCTAssertEqual(strings.count, 2)
    }

    func testAppendImage_whenStringTableIsFullAndPathIsEmpty_shouldRecoverTheEmptyPath() throws {
        // -- Arrange --
        let collectionID = Records.ID(rawValue: UUID())
        let limits = Records.Capacities(images: 2, frames: 0, nodes: 0, stringBytes: 2)
        do {
            let backend = try SentryMmapHangPersistence(
                id: collectionID, createdAt: createdAt, sdkVersion: Self.defaultSDKVersion, capacities: limits, store: store
            )
            _ = try backend.appendImage(.init(path: "/a", debugUUID: nil, loadAddress: 0x1000, size: 0x1000, preferredLoadAddress: nil))

            // -- Act --
            _ = try backend.appendImage(.init(path: "", debugUUID: nil, loadAddress: 0x2000, size: 0x1000, preferredLoadAddress: nil))
        }

        // -- Assert --
        let view = try SentryMmapHangPersistence.openReadView(id: collectionID, maximumCapacities: limits, store: store)
        XCTAssertEqual(try view.image(at: 0).path, "/a")
        XCTAssertEqual(try view.image(at: 1).path, "")
    }

    func testOpenReadView_whenSDKVersionReachesFieldLimit_shouldKeepTheLongestValidUTF8Prefix() throws {
        // -- Arrange --
        let fullWidth = "9.37.0-" + String(repeating: "é", count: 60)
        let wholeScalars = "9.37.0-" + String(repeating: "a", count: 57) + String(repeating: "é", count: 30)
        let cases = [
            (version: fullWidth, expected: fullWidth, description: "127-byte version fits"),
            (version: fullWidth + "a", expected: fullWidth, description: "128-byte version truncates"),
            (version: wholeScalars + "📦", expected: wholeScalars, description: "A split scalar is removed")
        ]

        for (version, expected, description) in cases {
            // -- Act --
            let collectionID = try createCollectionWithOneSample(sdkVersion: version)
            let view = try SentryMmapHangPersistence.openReadView(id: collectionID, maximumCapacities: capacities, store: store)

            // -- Assert --
            XCTAssertEqual(view.sdkVersion, expected, description)
            XCTAssertEqual(try view.node(at: 0).exclusiveSampleCount, 1, description)
        }
    }

    func testOpenReadView_whenReportedSDKVersionContainsNUL_shouldOmitIt() throws {
        // -- Arrange --
        let collectionID = try createCollectionWithOneSample(sdkVersion: "9.37.0\0wrapper")

        // -- Act --
        let view = try SentryMmapHangPersistence.openReadView(id: collectionID, maximumCapacities: capacities, store: store)

        // -- Assert --
        XCTAssertTrue(view.sdkVersion.isEmpty)
    }

    func testInit_whenCapacitySizeOverflows_shouldRemoveOnlyTheNewDirectory() throws {
        // -- Arrange --
        let retainedID = Records.ID(rawValue: UUID())
        _ = try store.createDirectory(for: retainedID)
        let collectionID = Records.ID(rawValue: UUID())
        let invalidLimits = Records.Capacities(images: 1, frames: Int.max, nodes: 1, stringBytes: 1)

        // -- Act & Assert --
        XCTAssertThrowsError(try SentryMmapHangPersistence(
            id: collectionID, createdAt: createdAt, sdkVersion: Self.defaultSDKVersion, capacities: invalidLimits, store: store
        )) {
            XCTAssertEqual($0 as? SentryHangMappedStorageError, .invalidCapacity)
        }
        XCTAssertEqual(store.listCollectionIDs(), [retainedID])
    }

    func testInit_whenIDAlreadyExists_shouldLeaveTheExistingCollectionIntact() throws {
        // -- Arrange --
        let collectionID = try createCollectionWithOneSample()

        // -- Act & Assert --
        XCTAssertThrowsError(try SentryMmapHangPersistence(
            id: collectionID, createdAt: createdAt, sdkVersion: Self.defaultSDKVersion, capacities: capacities, store: store
        ))
        let view = try SentryMmapHangPersistence.openReadView(id: collectionID, maximumCapacities: capacities, store: store)
        XCTAssertEqual(try view.node(at: 0).exclusiveSampleCount, 1)
    }

    func testOpenReadView_whenMetadataVersionIsUnsupported_shouldRejectTheCollection() throws {
        // -- Arrange --
        let collectionID = try createCollectionWithOneSample()
        let directory = try XCTUnwrap(store.existingDirectory(for: collectionID))
        try writeWord(0x0000_0002_444D_4853, at: 0, in: directory.appendingPathComponent("metadata.bin"))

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
        try handle.truncate(atOffset: 47)
        try handle.close()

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
        try writeWord(99, at: 80, in: directory.appendingPathComponent("nodes.bin"))

        // -- Act --
        let view = try SentryMmapHangPersistence.openReadView(id: collectionID, maximumCapacities: capacities, store: store)

        // -- Assert --
        XCTAssertEqual(view.nodeCount, 1)
        XCTAssertEqual(try view.node(at: 0).exclusiveSampleCount, 1)
        XCTAssertThrowsError(try view.node(at: 1))
    }

    func testOpenReadView_whenTableBelongsToAnotherCollection_shouldRejectTheCollection() throws {
        // -- Arrange --
        let collectionID = try createCollectionWithOneSample()
        let otherID = try createCollectionWithOneSample()
        let directory = try XCTUnwrap(store.existingDirectory(for: collectionID))
        let otherDirectory = try XCTUnwrap(store.existingDirectory(for: otherID))
        let otherFrames = try Data(contentsOf: otherDirectory.appendingPathComponent("frames.bin"))
        try otherFrames.write(to: directory.appendingPathComponent("frames.bin"))

        // -- Act & Assert --
        XCTAssertThrowsError(try SentryMmapHangPersistence.openReadView(id: collectionID, maximumCapacities: capacities, store: store)) {
            XCTAssertEqual($0 as? SentryHangMappedStorageError, .invalidLayout)
        }
    }

    func testReadView_whenOnDiskCountChanges_shouldKeepTheValidatedCount() throws {
        // -- Arrange --
        let collectionID = try createCollectionWithOneSample()
        let view = try SentryMmapHangPersistence.openReadView(id: collectionID, maximumCapacities: capacities, store: store)
        let directory = try XCTUnwrap(store.existingDirectory(for: collectionID))

        // -- Act --
        try writeWord(0, at: 24, in: directory.appendingPathComponent("nodes.bin"))

        // -- Assert --
        XCTAssertEqual(view.nodeCount, 1)
        XCTAssertEqual(try view.node(at: 0).exclusiveSampleCount, 1)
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

    private func createCollectionWithOneSample(sdkVersion: String = SentryMmapHangPersistenceTests.defaultSDKVersion) throws -> Records.ID {
        let collectionID = Records.ID(rawValue: UUID())
        let backend = try SentryMmapHangPersistence(
            id: collectionID, createdAt: createdAt, sdkVersion: sdkVersion, capacities: capacities, store: store
        )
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
