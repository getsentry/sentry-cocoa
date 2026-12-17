#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import XCTest

final class SentryMmapHangPersistenceReadViewTests: XCTestCase {
    func testOpenReadView_whenCollectionIsMissing_shouldReportMissingCollection() throws {
        // -- Arrange --
        let store = try makeMappedTestHangStore()
        let fixture = SentryMmapHangV1Fixture()

        // -- Act & Assert --
        XCTAssertThrowsError(try SentryMmapHangPersistence.openReadView(id: fixture.id, maximumCapacities: fixture.capacities, store: store)) {
            XCTAssertEqual($0 as? SentryHangMappedStorageError, .missingCollection)
        }
        XCTAssertTrue(store.listCollectionIDs().isEmpty)
    }

    func testOpenReadView_whenMetadataIDDoesNotMatchTheDirectory_shouldRejectTheCollection() throws {
        // -- Act & Assert --
        XCTAssertThrowsError(try openFixture(editing: "metadata.bin") { $0[8] = 0xFF }) {
            XCTAssertEqual($0 as? SentryHangMappedStorageError, .invalidLayout)
        }
    }

    func testOpenReadView_whenCreationTimeIsNotFinite_shouldRejectTheCollection() throws {
        // -- Act & Assert --
        XCTAssertThrowsError(try openFixture(editing: "metadata.bin") { $0.replaceSubrange(24..<32, with: mappedTestWords(0x7FF0_0000_0000_0000)) }) {
            XCTAssertEqual($0 as? SentryHangMappedStorageError, .invalidLayout)
        }
    }

    func testImage_whenPathContainsInvalidUTF8_shouldRejectTheImageOnDecode() throws {
        // -- Arrange --
        let view = try openFixture(editing: "strings.bin") { $0[32] = 0xFF }

        // -- Act & Assert --
        XCTAssertThrowsError(try view.image(at: 0)) {
            XCTAssertEqual($0 as? SentryHangMappedStorageError, .invalidLayout)
        }
        XCTAssertEqual(try view.image(at: 1).path, "/b")
    }

    func testImage_whenPresenceFlagsContainAnUnknownBit_shouldRejectTheImageOnDecode() throws {
        // -- Arrange --
        let view = try openFixture(editing: "images.bin") { $0[72] = 0x80 }

        // -- Act & Assert --
        XCTAssertThrowsError(try view.image(at: 0)) {
            XCTAssertEqual($0 as? SentryHangMappedStorageError, .invalidLayout)
        }
    }

    func testFrame_whenImageIndexCannotFitAnInt_shouldRejectTheFrameOnDecode() throws {
        // -- Arrange --
        let view = try openFixture(editing: "frames.bin") { $0.replaceSubrange(40..<48, with: mappedTestWords(UInt64.max - 1)) }

        // -- Act & Assert --
        XCTAssertThrowsError(try view.frame(at: 0)) {
            XCTAssertEqual($0 as? SentryHangMappedStorageError, .invalidLayout)
        }
    }

    func testNode_whenParentTagIsUnknown_shouldRejectTheNodeOnDecode() throws {
        // -- Arrange --
        let view = try openFixture(editing: "nodes.bin") { $0[40] = 0xFF }

        // -- Act & Assert --
        XCTAssertThrowsError(try view.node(at: 0)) {
            XCTAssertEqual($0 as? SentryHangMappedStorageError, .invalidLayout)
        }
    }

    private func openFixture(editing fileName: String, edit: (inout Data) -> Void) throws -> SentryMmapHangPersistence.ReadView {
        let fixture = SentryMmapHangV1Fixture()
        let store = try makeMappedTestHangStore()
        let directory = try store.createDirectory(for: fixture.id)
        for (name, originalBytes) in fixture.files {
            var bytes = originalBytes
            if name == fileName {
                edit(&bytes)
            }
            try bytes.write(to: directory.appendingPathComponent(name))
        }
        return try SentryMmapHangPersistence.openReadView(id: fixture.id, maximumCapacities: fixture.capacities, store: store)
    }
}
