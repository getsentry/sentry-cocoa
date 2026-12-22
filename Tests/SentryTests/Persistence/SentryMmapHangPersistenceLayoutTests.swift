#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import XCTest

final class SentryMmapHangPersistenceLayoutTests: XCTestCase {
    func testMappedFiles_whenRecordsAreWritten_shouldMatchTheV1Bytes() throws {
        // -- Arrange --
        let fixture = SentryMmapHangV1Fixture()
        let store = try makeMappedTestHangStore()

        // -- Act --
        let recordCapacities: SentryHangPersistence.RecordCapacities
        do {
            let backend: any SentryHangPersistenceBackend = try SentryMmapHangPersistence(
                id: fixture.id, createdAt: fixture.createdAt, sdkVersion: fixture.sdkVersion, capacities: fixture.capacities, store: store
            )
            recordCapacities = backend.recordCapacities
            let firstImageID = try backend.appendImage(fixture.firstImage)
            let firstFrameID = try backend.appendFrame(.init(instructionAddress: 0x0102_0304_0506_0708, imageID: firstImageID))
            let firstRootID = try backend.appendNode(.init(parent: .root(threadID: 8), frameID: firstFrameID))
            let secondFrameID = try backend.appendFrame(.init(instructionAddress: 0x2000, imageID: nil))
            let childID = try backend.appendNode(.init(parent: .node(firstRootID), frameID: secondFrameID))
            try backend.recordSample(endingAt: childID)
            try backend.recordSample(endingAt: childID)

            let secondImageID = try backend.appendImage(fixture.secondImage)
            let thirdFrameID = try backend.appendFrame(.init(instructionAddress: 0x3100, imageID: secondImageID))
            let secondRootID = try backend.appendNode(.init(parent: .root(threadID: UInt64.max), frameID: thirdFrameID))
            try backend.recordSample(endingAt: secondRootID)
        }

        // -- Assert --
        XCTAssertEqual([recordCapacities.images, recordCapacities.frames, recordCapacities.nodes], [3, 4, 4])
        let directory = try XCTUnwrap(store.existingDirectory(for: fixture.id))
        let expectedFiles = fixture.files
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: directory.path)), Set(expectedFiles.keys))
        XCTAssertNil(try SentryMmapHangPersistence.Episode.Reader().read(from: directory, id: fixture.id))
        for (name, expectedBytes) in expectedFiles {
            XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(name)), expectedBytes, name)
        }
    }

    func testOpenReadView_whenOpeningTheLiteralV1Fixture_shouldDecodeEveryRecord() throws {
        // -- Arrange --
        let fixture = SentryMmapHangV1Fixture()
        let store = try makeMappedTestHangStore()
        let directory = try store.createDirectory(for: fixture.id)
        for (name, bytes) in fixture.files {
            try bytes.write(to: directory.appendingPathComponent(name))
        }
        let maximumCapacities = SentryHangPersistence.Capacities(images: 10, frames: 10, nodes: 10, stringBytes: 32)

        // -- Act --
        let view = try SentryMmapHangPersistence.openReadView(id: fixture.id, maximumCapacities: maximumCapacities, store: store)

        // -- Assert --
        XCTAssertEqual(view.createdAt, fixture.createdAt)
        XCTAssertEqual(view.sdkVersion, fixture.sdkVersion)
        XCTAssertEqual(view.imageCount, 2)
        XCTAssertEqual(view.frameCount, 3)
        XCTAssertEqual(view.nodeCount, 3)
        XCTAssertEqual(try (0..<view.imageCount).map(view.image(at:)), [fixture.firstImage, fixture.secondImage])
        XCTAssertEqual(try (0..<view.frameCount).map(view.frame(at:)), [
            .init(instructionAddress: 0x0102_0304_0506_0708, imageID: .init(rawValue: 0)),
            .init(instructionAddress: 0x2000, imageID: nil),
            .init(instructionAddress: 0x3100, imageID: .init(rawValue: 1))
        ])
        let nodes = try (0..<view.nodeCount).map(view.node(at:))
        XCTAssertEqual(nodes.map(\.identity), [
            .init(parent: .root(threadID: 8), frameID: .init(rawValue: 0)),
            .init(parent: .node(.init(rawValue: 0)), frameID: .init(rawValue: 1)),
            .init(parent: .root(threadID: UInt64.max), frameID: .init(rawValue: 2))
        ])
        XCTAssertEqual(nodes.map(\.exclusiveSampleCount), [0, 2, 1])
    }
}
