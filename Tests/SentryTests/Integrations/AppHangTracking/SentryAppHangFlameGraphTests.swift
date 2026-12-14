#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import XCTest

final class SentryAppHangFlameGraphTests: XCTestCase {
    func testAppend_whenStacksShareCallers_shouldAggregateAndAttributeOnlyMainThread() throws {
        // -- Arrange --
        var graph = SentryAppHangFlameGraph()
        let main = makeThread(id: 1, main: true, addresses: ["0x1000", "0x1001"])
        let worker = makeThread(id: 0, main: false, addresses: ["0x1000"])
        let otherMainStack = makeThread(id: 1, main: true, addresses: ["0x1000", "0x1002"])

        // -- Act --
        XCTAssertTrue(graph.append(threads: [worker, main], images: []))
        XCTAssertTrue(graph.append(threads: [otherMainStack], images: []))
        let payload = try XCTUnwrap(graph.makePayload())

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
        var graph = SentryAppHangFlameGraph()
        let main = makeThread(id: 0, main: true, addresses: ["0x1000"])
        XCTAssertTrue(graph.append(threads: [main], images: []))
        let first = try XCTUnwrap(graph.makePayload())

        // -- Act --
        XCTAssertTrue(graph.append(threads: [main], images: []))
        let updated = try XCTUnwrap(graph.makePayload())

        // -- Assert --
        XCTAssertEqual(first.nodes.map(\.sampleCount), [1])
        XCTAssertEqual(updated.nodes.map(\.sampleCount), [2])
    }

    func testAppend_whenFramesReferenceAnImage_shouldPreserveOriginalDebugMetadata() throws {
        // -- Arrange --
        var graph = SentryAppHangFlameGraph()
        let main = makeThread(id: 0, main: true, addresses: ["0x1001", "0x1002"])
        main.stacktrace?.frames.forEach { $0.imageAddress = "0x1000" }
        let image = DebugMeta()
        image.type = "macho"
        image.debugID = "84a04d24-0e60-3810-a8c0-90a65e2df61a"
        image.imageAddress = "0x1000"
        image.imageSize = 4_096
        image.codeFile = "/Example.app/Example"

        // -- Act --
        XCTAssertTrue(graph.append(threads: [main], images: [image]))
        XCTAssertTrue(graph.append(threads: [main], images: [image]))
        let payload = try XCTUnwrap(graph.makePayload())

        // -- Assert --
        let images = payload.debugMeta.images
        XCTAssertEqual(images.count, 1)
        XCTAssertEqual(images.first?.debugID, image.debugID)
        XCTAssertEqual(images.first?.imageAddress, "0x1000")
        XCTAssertEqual(images.first?.imageSize, 4_096)
    }

    func testAppend_whenNodeLimitCutsThroughStack_shouldRetainValidPrefix() throws {
        // -- Arrange --
        var graph = SentryAppHangFlameGraph()
        let main = makeThread(id: 0, main: true, addresses: Array(repeating: "0x1000", count: 99))
        let root = try XCTUnwrap(main.stacktrace?.frames.first)
        // Each new root creates a distinct path. 202 paths of 99 nodes leave room for two more nodes.
        for index in 0..<202 {
            root.instructionAddress = String(format: "0x%x", 0x2000 + index)
            XCTAssertTrue(graph.append(threads: [main], images: []))
        }
        root.instructionAddress = "0x3000"

        // -- Act --
        let canContinue = graph.append(threads: [main], images: [])

        // -- Assert --
        XCTAssertFalse(canContinue)
        XCTAssertFalse(graph.append(threads: [main], images: []))
        let payload = try XCTUnwrap(graph.makePayload())
        XCTAssertEqual(payload.nodes.count, 20_000)
        XCTAssertEqual(payload.frames.count, 204)
        XCTAssertEqual(payload.trees.first?.roots.last?.value, 19_998)
        XCTAssertEqual(payload.nodes.dropLast().last?.children?.map(\.value), [19_999])
        XCTAssertNil(payload.nodes.last?.children)
    }

    func testMakePayload_whenNoMainThreadFramesWereCaptured_shouldReturnNil() {
        // -- Arrange --
        var graph = SentryAppHangFlameGraph()
        let worker = makeThread(id: 1, main: false, addresses: ["0x1000"])

        // -- Act --
        XCTAssertTrue(graph.append(threads: [worker], images: []))

        // -- Assert --
        XCTAssertNil(graph.makePayload())
    }

    private func makeThread(id: Int, main: Bool, addresses: [String]) -> SentryThread {
        let thread = SentryThread(threadId: NSNumber(value: id))
        thread.isMain = NSNumber(value: main)
        thread.stacktrace = SentryStacktrace(frames: addresses.map { address in
            let frame = Frame()
            frame.instructionAddress = address
            return frame
        }, registers: [:])
        return thread
    }
}
