#if SWIFT_PACKAGE && !SDK_V10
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
        let data = try graph.encode()
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        // -- Assert --
        XCTAssertEqual(payload["version"] as? String, "1")
        XCTAssertEqual(payload["platform"] as? String, "cocoa")
        let frames = try XCTUnwrap(payload["frames"] as? [[String: Any]])
        XCTAssertEqual(frames.compactMap { $0["instruction_addr"] as? String }, ["0x1000", "0x1001", "0x1002"])
        let trees = try XCTUnwrap(payload["trees"] as? [[String: Any]])
        let nodes = try XCTUnwrap(payload["nodes"] as? [[String: Any]])
        XCTAssertEqual(trees.compactMap { $0["thread_attributed"] as? Bool }, [true, false])
        XCTAssertEqual(trees.compactMap { $0["roots"] as? [Int] }, [[0], [2]])
        XCTAssertEqual(nodes.compactMap { $0["sample_count"] as? Int }, [2, 1, 1, 1])
        XCTAssertEqual(nodes.first?["children"] as? [Int], [1, 3])
    }

    func testAppend_whenBudgetIsReached_shouldRetainValidPartialGraph() throws {
        // -- Arrange --
        let limit = 512
        var graph = SentryAppHangFlameGraph(byteLimit: limit)
        XCTAssertTrue(graph.append(threads: [makeThread(id: 0, main: true, addresses: ["0x1000"])], images: []))
        let before = try graph.encode()
        let oversized = makeThread(id: 0, main: true, addresses: ["0x1001"])
        oversized.stacktrace?.frames.first?.package = String(repeating: "\"\\\n", count: 1_000)

        // -- Act --
        XCTAssertFalse(graph.append(threads: [oversized], images: []))
        let after = try graph.encode()

        // -- Assert --
        XCTAssertLessThanOrEqual(after.count, limit)
        XCTAssertEqual(try JSONSerialization.jsonObject(with: after) as? NSDictionary,
                       try JSONSerialization.jsonObject(with: before) as? NSDictionary)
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
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: graph.encode()) as? [String: Any])

        // -- Assert --
        let debugMeta = try XCTUnwrap(payload["debug_meta"] as? [String: Any])
        let images = try XCTUnwrap(debugMeta["images"] as? [[String: Any]])
        XCTAssertEqual(images.count, 1)
        XCTAssertEqual(images.first?["debug_id"] as? String, image.debugID)
        XCTAssertEqual(images.first?["image_addr"] as? String, "0x1000")
        XCTAssertEqual(images.first?["image_size"] as? Int, 4_096)
    }

    func testEncode_whenNoMainThreadFramesWereCaptured_shouldFail() {
        // -- Arrange --
        var graph = SentryAppHangFlameGraph()
        let worker = makeThread(id: 1, main: false, addresses: ["0x1000"])

        // -- Act --
        XCTAssertTrue(graph.append(threads: [worker], images: []))

        // -- Assert --
        XCTAssertThrowsError(try graph.encode()) { error in
            XCTAssertEqual(error as? SentryAppHangFlameGraph.Failure, .missingMainThread)
        }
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
