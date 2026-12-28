#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import XCTest

final class SentryInMemoryHangPersistenceTests: XCTestCase {
    func testRecordSample_whenStackEndsAtAChild_shouldIncrementOnlyItsCount() throws {
        // -- Arrange --
        let backend = SentryInMemoryHangPersistence(capacities: .init(images: 1, frames: 2, nodes: 2, stringBytes: 8))
        let image = SentryHangPersistence.Image(path: "/TestApp", debugUUID: nil, loadAddress: 0x1000, size: 0x1000, preferredLoadAddress: nil)
        let imageID = try backend.appendImage(image)
        let firstFrameID = try backend.appendFrame(.init(instructionAddress: 0x1100, imageID: imageID))
        let secondFrameID = try backend.appendFrame(.init(instructionAddress: 0x1200, imageID: nil))
        let rootID = try backend.appendNode(.init(parent: .root(threadID: 1), frameID: firstFrameID))
        let childID = try backend.appendNode(.init(parent: .node(rootID), frameID: secondFrameID))

        // -- Act --
        try backend.recordSample(endingAt: childID)
        try backend.recordSample(endingAt: childID)

        // -- Assert --
        XCTAssertEqual(backend.images, [image])
        XCTAssertEqual(backend.frames, [
            .init(instructionAddress: 0x1100, imageID: .init(rawValue: 0)),
            .init(instructionAddress: 0x1200, imageID: nil)
        ])
        XCTAssertEqual(backend.nodes.map(\.identity), [
            .init(parent: .root(threadID: 1), frameID: .init(rawValue: 0)),
            .init(parent: .node(.init(rawValue: 0)), frameID: .init(rawValue: 1))
        ])
        XCTAssertEqual(backend.nodes.map(\.exclusiveSampleCount), [0, 2])
    }

    func testAppendImage_whenPathExceedsUTF8Budget_shouldNotConsumeAnImageSlot() throws {
        // -- Arrange --
        let backend = SentryInMemoryHangPersistence(capacities: .init(images: 1, frames: 0, nodes: 0, stringBytes: 3))
        let longImage = SentryHangPersistence.Image(path: "/éx", debugUUID: nil, loadAddress: 0x1000, size: 0x1000, preferredLoadAddress: nil)
        let fittingImage = SentryHangPersistence.Image(path: "/é", debugUUID: nil, loadAddress: 0x1000, size: 0x1000, preferredLoadAddress: nil)

        // -- Act --
        XCTAssertThrowsError(try backend.appendImage(longImage)) {
            XCTAssertEqual($0 as? SentryHangPersistence.WriteError, .capacityExceeded)
        }
        let imageID = try backend.appendImage(fittingImage)

        // -- Assert --
        XCTAssertEqual(imageID.rawValue, 0)
        XCTAssertEqual(backend.images, [fittingImage])
    }

    func testAppendRecords_whenEveryTableIsFull_shouldRejectAdditionalRecords() throws {
        // -- Arrange --
        let backend = SentryInMemoryHangPersistence(capacities: .init(images: 1, frames: 1, nodes: 1, stringBytes: 16))
        let image = SentryHangPersistence.Image(path: "/TestApp", debugUUID: nil, loadAddress: 0x1000, size: 0x1000, preferredLoadAddress: nil)
        let imageID = try backend.appendImage(image)
        let frame = SentryHangPersistence.Frame(instructionAddress: 0x1100, imageID: imageID)
        let frameID = try backend.appendFrame(frame)
        let node = SentryHangPersistence.Node.Identity(parent: .root(threadID: 1), frameID: frameID)
        _ = try backend.appendNode(node)

        // -- Act & Assert --
        XCTAssertThrowsError(try backend.appendImage(image)) {
            XCTAssertEqual($0 as? SentryHangPersistence.WriteError, .capacityExceeded)
        }
        XCTAssertThrowsError(try backend.appendFrame(frame)) {
            XCTAssertEqual($0 as? SentryHangPersistence.WriteError, .capacityExceeded)
        }
        XCTAssertThrowsError(try backend.appendNode(node)) {
            XCTAssertEqual($0 as? SentryHangPersistence.WriteError, .capacityExceeded)
        }
        XCTAssertEqual(backend.images, [image])
        XCTAssertEqual(backend.frames, [frame])
        XCTAssertEqual(backend.nodes.map(\.identity), [node])
        XCTAssertEqual(backend.nodes.map(\.exclusiveSampleCount), [0])
    }
}
