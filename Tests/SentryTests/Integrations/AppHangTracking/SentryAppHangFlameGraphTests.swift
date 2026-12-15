#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import XCTest

final class SentryAppHangFlameGraphTests: XCTestCase {
    private typealias Records = SentryHangPersistence

    func testMakePayload_whenStacksShareCallers_shouldAggregateAndAttributeOnlyMainThread() throws {
        // -- Arrange --
        let backend = SentryInMemoryHangPersistence(capacities: .init(images: 0, frames: 3, nodes: 4, stringBytes: 0))
        let recorder = SentryHangStackRecorder(backend: backend)
        try record([0x1000, 0x1001], on: 0, using: recorder)
        try record([0x1000], on: 1, using: recorder)
        try record([0x1000, 0x1002], on: 0, using: recorder)

        // -- Act --
        let payload = try XCTUnwrap(makePayload(backend))

        // -- Assert --
        XCTAssertEqual(payload.version, "1")
        XCTAssertEqual(payload.platform, "cocoa")
        XCTAssertEqual(payload.frames.map(\.instructionAddress), ["0x1000", "0x1001", "0x1002"])
        XCTAssertEqual(payload.trees.map(\.threadAttributed), [true, false])
        XCTAssertEqual(payload.trees.map { $0.roots.map(\.value) }, [[0], [2]])
        XCTAssertEqual(payload.nodes.map(\.sampleCount), [2, 1, 1, 1])
        XCTAssertEqual(payload.nodes.first?.children?.map(\.value), [1, 3])
    }

    func testMakePayload_whenMoreSamplesAreAdded_shouldKeepEarlierSnapshotUnchanged() throws {
        // -- Arrange --
        let backend = SentryInMemoryHangPersistence(capacities: .init(images: 0, frames: 1, nodes: 1, stringBytes: 0))
        let recorder = SentryHangStackRecorder(backend: backend)
        try record([0x1000], on: 0, using: recorder)
        let first = try XCTUnwrap(makePayload(backend))

        // -- Act --
        try record([0x1000], on: 0, using: recorder)
        let updated = try XCTUnwrap(makePayload(backend))

        // -- Assert --
        XCTAssertEqual(first.nodes.map(\.sampleCount), [1])
        XCTAssertEqual(updated.nodes.map(\.sampleCount), [2])
    }

    func testMakePayload_whenFramesReferenceAnImage_shouldPreserveOriginalDebugMetadata() throws {
        // -- Arrange --
        let backend = SentryInMemoryHangPersistence(capacities: .init(images: 1, frames: 2, nodes: 2, stringBytes: 32))
        let recorder = SentryHangStackRecorder(backend: backend)
        let debugID = "84a04d24-0e60-3810-a8c0-90a65e2df61a"
        let image = Records.Image(
            path: "/Example.app/Example", debugUUID: try XCTUnwrap(UUID(uuidString: debugID)),
            loadAddress: 0x1000, size: 4_096, preferredLoadAddress: nil
        )
        try recorder.recordStack([
            .init(instructionAddress: 0x1001, image: image),
            .init(instructionAddress: 0x1002, image: image)
        ], forThread: 0)

        // -- Act --
        let payload = try XCTUnwrap(makePayload(backend, inApp: [image: true]))

        // -- Assert --
        let images = payload.debugMeta.images
        XCTAssertEqual(images.count, 1)
        XCTAssertEqual(images.first?.debugID, debugID)
        XCTAssertEqual(images.first?.imageAddress, "0x1000")
        XCTAssertEqual(images.first?.imageSize, 4_096)
        XCTAssertEqual(payload.frames.map(\.inApp), [true, true])
        XCTAssertEqual(payload.frames.map(\.package), [image.path, image.path])
    }

    func testMakePayload_whenAnObservationWasIncomplete_shouldIgnoreItsRecords() throws {
        // -- Arrange --
        let backend = SentryInMemoryHangPersistence(capacities: .init(images: 0, frames: 4, nodes: 3, stringBytes: 0))
        let recorder = SentryHangStackRecorder(backend: backend)
        try record([0x1000], on: 0, using: recorder)
        XCTAssertThrowsError(try record([0x2000, 0x2001, 0x2002], on: 0, using: recorder)) {
            XCTAssertEqual($0 as? Records.WriteError, .capacityExceeded)
        }
        XCTAssertEqual(backend.nodes.count, 3)

        // -- Act --
        let payload = try XCTUnwrap(makePayload(backend))

        // -- Assert --
        XCTAssertEqual(payload.frames.map(\.instructionAddress), ["0x1000"])
        XCTAssertEqual(payload.nodes.map(\.sampleCount), [1])
        XCTAssertEqual(payload.trees.first?.roots.map(\.value), [0])
    }

    func testMakePayload_whenNoMainThreadFramesWereCaptured_shouldReturnNil() throws {
        // -- Arrange --
        let backend = SentryInMemoryHangPersistence(capacities: .init(images: 0, frames: 1, nodes: 1, stringBytes: 0))
        let recorder = SentryHangStackRecorder(backend: backend)
        try record([0x1000], on: 1, using: recorder)

        // -- Act & Assert --
        XCTAssertNil(makePayload(backend))
    }

    private func record(_ addresses: [UInt64], on threadID: UInt64, using recorder: SentryHangStackRecorder) throws {
        try recorder.recordStack(addresses.map { .init(instructionAddress: $0, image: nil) }, forThread: threadID)
    }

    private func makePayload(
        _ backend: SentryInMemoryHangPersistence, inApp: [Records.Image: Bool] = [:]
    ) -> SentryAppHangFlameGraph.Payload? {
        SentryAppHangFlameGraph.makePayload(
            images: backend.images, frames: backend.frames, nodes: backend.nodes, attributedThreadID: 0, inApp: inApp
        )
    }
}
