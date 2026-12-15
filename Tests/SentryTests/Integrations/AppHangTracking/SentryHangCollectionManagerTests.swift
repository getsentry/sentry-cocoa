#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import XCTest

final class SentryHangCollectionManagerTests: XCTestCase {
    private typealias Records = SentryHangPersistence

    func testRecordStack_whenRepeated_shouldReuseRecordsAndOnlyIncrementTheTerminalNode() throws {
        // -- Arrange --
        let image = Records.Image(path: "/TestApp", debugUUID: UUID(), loadAddress: 0x1000, size: 0x1000, preferredLoadAddress: 0x4000)
        let backend = SentryInMemoryHangPersistence(capacities: .init(images: 1, frames: 2, nodes: 2, stringBytes: 8))
        let manager = SentryHangCollectionManager(backend: backend)
        let stack: [Records.CapturedFrame] = [
            .init(instructionAddress: 0x1100, image: image),
            .init(instructionAddress: 0x1200, image: image)
        ]

        // -- Act --
        try manager.recordStack(stack, forThread: 1)
        try manager.recordStack(stack, forThread: 1)

        // -- Assert --
        XCTAssertEqual(backend.images, [image])
        XCTAssertEqual(backend.frames, [
            .init(instructionAddress: 0x1100, imageID: .init(rawValue: 0)),
            .init(instructionAddress: 0x1200, imageID: .init(rawValue: 0))
        ])
        XCTAssertEqual(backend.nodes.map(\.identity), [
            .init(parent: .root(threadID: 1), frameID: .init(rawValue: 0)),
            .init(parent: .node(.init(rawValue: 0)), frameID: .init(rawValue: 1))
        ])
        XCTAssertEqual(backend.nodes.map(\.exclusiveSampleCount), [0, 2])
    }

    func testRecordStack_whenFramesRepeatWithinAndAcrossThreads_shouldPreserveIndependentCallPaths() throws {
        // -- Arrange --
        let backend = SentryInMemoryHangPersistence(capacities: .init(images: 0, frames: 1, nodes: 4, stringBytes: 0))
        let manager = SentryHangCollectionManager(backend: backend)
        let frame = Records.CapturedFrame(instructionAddress: 0x1100, image: nil)

        // -- Act --
        try manager.recordStack([frame, frame], forThread: 1)
        try manager.recordStack([frame], forThread: 1)
        try manager.recordStack([frame, frame], forThread: 2)

        // -- Assert --
        XCTAssertEqual(backend.frames, [.init(instructionAddress: 0x1100, imageID: nil)])
        XCTAssertEqual(backend.nodes.map(\.identity), [
            .init(parent: .root(threadID: 1), frameID: .init(rawValue: 0)),
            .init(parent: .node(.init(rawValue: 0)), frameID: .init(rawValue: 0)),
            .init(parent: .root(threadID: 2), frameID: .init(rawValue: 0)),
            .init(parent: .node(.init(rawValue: 2)), frameID: .init(rawValue: 0))
        ])
        XCTAssertEqual(backend.nodes.map(\.exclusiveSampleCount), [1, 1, 0, 1])
    }

    func testRecordStack_whenNodeCapacityRunsOutMidStack_shouldKeepPriorCountsAndStopCollection() throws {
        // -- Arrange --
        let backend = SentryInMemoryHangPersistence(capacities: .init(images: 0, frames: 3, nodes: 2, stringBytes: 0))
        let manager = SentryHangCollectionManager(backend: backend)
        let root = Records.CapturedFrame(instructionAddress: 0x1100, image: nil)
        let child = Records.CapturedFrame(instructionAddress: 0x1200, image: nil)
        let leaf = Records.CapturedFrame(instructionAddress: 0x1300, image: nil)
        try manager.recordStack([root], forThread: 1)

        // -- Act --
        XCTAssertThrowsError(try manager.recordStack([root, child, leaf], forThread: 1)) {
            XCTAssertEqual($0 as? Records.WriteError, .capacityExceeded)
        }
        XCTAssertThrowsError(try manager.recordStack([root], forThread: 1)) {
            XCTAssertEqual($0 as? Records.WriteError, .capacityExceeded)
        }

        // -- Assert --
        XCTAssertEqual(backend.nodes.map(\.exclusiveSampleCount), [1, 0])
    }

    func testRecordStack_whenImageCapacityIsReached_shouldNotPublishTheFrame() {
        // -- Arrange --
        let backend = SentryInMemoryHangPersistence(capacities: .init(images: 0, frames: 1, nodes: 1, stringBytes: 8))
        let manager = SentryHangCollectionManager(backend: backend)
        let image = Records.Image(path: "/TestApp", debugUUID: nil, loadAddress: 0x1000, size: 0x1000, preferredLoadAddress: nil)
        let stack: [Records.CapturedFrame] = [.init(instructionAddress: 0x1100, image: image)]

        // -- Act --
        XCTAssertThrowsError(try manager.recordStack(stack, forThread: 1)) {
            XCTAssertEqual($0 as? Records.WriteError, .capacityExceeded)
        }

        // -- Assert --
        XCTAssertTrue(backend.images.isEmpty)
        XCTAssertTrue(backend.frames.isEmpty)
        XCTAssertTrue(backend.nodes.isEmpty)
    }

    func testRecordStack_whenFrameCapacityIsReached_shouldNotPublishTheNode() {
        // -- Arrange --
        let backend = SentryInMemoryHangPersistence(capacities: .init(images: 0, frames: 0, nodes: 1, stringBytes: 0))
        let manager = SentryHangCollectionManager(backend: backend)
        let stack: [Records.CapturedFrame] = [.init(instructionAddress: 0x1100, image: nil)]

        // -- Act --
        XCTAssertThrowsError(try manager.recordStack(stack, forThread: 1)) {
            XCTAssertEqual($0 as? Records.WriteError, .capacityExceeded)
        }

        // -- Assert --
        XCTAssertTrue(backend.frames.isEmpty)
        XCTAssertTrue(backend.nodes.isEmpty)
    }

    func testRecordStack_whenImagePathExceedsUTF8Capacity_shouldNotPublishATruncatedImage() {
        // -- Arrange --
        let backend = SentryInMemoryHangPersistence(capacities: .init(images: 1, frames: 1, nodes: 1, stringBytes: 2))
        let manager = SentryHangCollectionManager(backend: backend)
        let image = Records.Image(path: "/é", debugUUID: nil, loadAddress: 0x1000, size: 0x1000, preferredLoadAddress: nil)
        let stack: [Records.CapturedFrame] = [.init(instructionAddress: 0x1100, image: image)]

        // -- Act --
        XCTAssertThrowsError(try manager.recordStack(stack, forThread: 1)) {
            XCTAssertEqual($0 as? Records.WriteError, .capacityExceeded)
        }

        // -- Assert --
        XCTAssertTrue(backend.images.isEmpty)
        XCTAssertTrue(backend.frames.isEmpty)
        XCTAssertTrue(backend.nodes.isEmpty)
    }

    func testRecordStack_whenStackIsEmpty_shouldNotCreateAnObservation() throws {
        // -- Arrange --
        let backend = SentryInMemoryHangPersistence(capacities: .init(images: 0, frames: 0, nodes: 0, stringBytes: 0))
        let manager = SentryHangCollectionManager(backend: backend)

        // -- Act --
        try manager.recordStack([], forThread: 1)

        // -- Assert --
        XCTAssertTrue(backend.nodes.isEmpty)
    }
}
