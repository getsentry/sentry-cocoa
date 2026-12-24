@_spi(Private) import SentryTestUtils
@_spi(Private) @testable import Sentry
import XCTest

extension SentryBinaryImageRevision: ExpressibleByIntegerLiteral {
    public init(integerLiteral value: UInt64) {
        self.init(changeTimestamp: value, infoArrayAddress: 0, imageCount: 0)
    }
}

extension SentryBinaryImageRecord {
    init(info: SentryBinaryImageInfo) {
        self.init(name: info.name, uuid: info.uuid, vmAddress: info.vmAddress, address: info.address, size: info.size)
    }
}

final class TestBinaryImageSource: SentryBinaryImageSource {
    private struct State {
        var revision: SentryBinaryImageRevision?
        var status: SentryBinaryImageAcquisition.Status = .complete
        var records: [SentryBinaryImageRecord] = []
        var startInvocations = 0
        var acquireInvocations = 0
        var stopInvocations = 0
    }

    private let state = SentryMutex(State())

    init(images: [SentryBinaryImageInfo] = []) {
        setImages(images, revision: 1)
    }

    var startInvocations: Int { state.withLock { $0.startInvocations } }
    var acquireInvocations: Int { state.withLock { $0.acquireInvocations } }
    var stopInvocations: Int { state.withLock { $0.stopInvocations } }

    func setImages(
        _ images: [SentryBinaryImageInfo],
        revision: SentryBinaryImageRevision?,
        status: SentryBinaryImageAcquisition.Status = .complete
    ) {
        state.withLock {
            $0.records = images.map(SentryBinaryImageRecord.init(info:))
            $0.revision = revision
            $0.status = status
        }
    }

    func start() {
        state.withLock { $0.startInvocations += 1 }
    }

    func stop() {
        state.withLock { $0.stopInvocations += 1 }
    }

    func currentRevision() -> SentryBinaryImageRevision? {
        state.withLock { $0.revision }
    }

    func acquireImages() -> SentryBinaryImageAcquisition {
        state.withLock { state in
            state.acquireInvocations += 1
            let ackRev: SentryBinaryImageRevision? = (state.status == .complete || state.status == .delta) ? state.revision : nil
            return SentryBinaryImageAcquisition(status: state.status, revision: ackRev, records: state.records)
        }
    }
}

final class SentryBinaryImageCacheTests: XCTestCase {
    private var source: TestBinaryImageSource!
    private var sut: SentryBinaryImageCache!

    override func setUp() {
        super.setUp()
        source = TestBinaryImageSource()
        sut = SentryBinaryImageCache(source: source, processInfoWrapper: MockSentryProcessInfo())
        sut.start(false)
    }

    override func tearDown() {
        LoadValidator.checkForDuplicatedSDKCallback = nil
        sut.stop()
        sut = nil
        source = nil
        super.tearDown()
    }

    func testInit_whenUsingPublicInitializer_shouldLoadImages() {
        // -- Arrange --
        let cache = SentryBinaryImageCache()
        defer { cache.stop() }

        // -- Act --
        cache.start(false)

        // -- Assert --
        XCTAssertFalse(cache.allImageRecords().isEmpty)
    }

    func testStart_whenAlreadyStarted_shouldNotResetCache() throws {
        // -- Arrange --
        source.setImages([makeBinaryImage(address: 100)], revision: 2)
        _ = sut.allImageRecords()

        // -- Act --
        sut.start(true)

        // -- Assert --
        let cache = try XCTUnwrap(sut.cache)
        XCTAssertEqual(cache.count, 1)
        XCTAssertEqual(sut.imageByAddress(100)?.name, "Expected Name at 100")
        XCTAssertEqual(source.startInvocations, 1)
    }

    func testStart_shouldAcquireSourceImages() throws {
        // -- Arrange --
        sut.stop()
        source.setImages([makeBinaryImage(address: 100)], revision: 2)

        // -- Act --
        sut.start(false)

        // -- Assert --
        XCTAssertEqual(try XCTUnwrap(sut.cache).count, 1)
        XCTAssertEqual(sut.imageByAddress(100)?.name, "Expected Name at 100")
    }

    func testStart_whenExecutablePathsHaveDifferentSpellings_shouldIdentifyMainImage() throws {
        // -- Arrange --
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { XCTAssertNoThrow(try FileManager.default.removeItem(at: directory)) }
        let executable = directory.appendingPathComponent("tool")
        try Data().write(to: executable)
        let link = directory.appendingPathComponent("tool-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: executable)
        let canonicalPath = executable.resolvingSymlinksInPath().path
        let processInfo = MockSentryProcessInfo()
        let image = makeBinaryImage(address: 100, name: canonicalPath)
        let unrelatedImage = makeBinaryImage(address: 200, name: "/unrelated/tool")
        source.setImages([image, unrelatedImage], revision: 1)

        for path in [link.path, directory.path + "/./tool", executable.path] {
            processInfo.overrides.processPath = path
            let cache = SentryBinaryImageCache(source: source, processInfoWrapper: processInfo)

            // -- Act --
            cache.start(false)

            // -- Assert --
            XCTAssertTrue(cache.isMainExecutableImage(image), path)
            XCTAssertFalse(cache.isMainExecutableImage(unrelatedImage), path)
            cache.stop()
        }
    }

    func testRefresh_whenExecutableWasMissingAtStart_shouldNotIdentifyLaterLoadAsMain() {
        // -- Arrange --
        let processInfo = MockSentryProcessInfo()
        processInfo.overrides.processPath = "/opt/bin/tool"
        let cache = SentryBinaryImageCache(source: source, processInfoWrapper: processInfo)
        cache.start(false)
        defer { cache.stop() }
        let image = makeBinaryImage(address: 100, name: "/opt/bin/tool")

        // -- Act --
        source.setImages([image], revision: 2, status: .delta)
        let images = cache.allImageRecords()

        // -- Assert --
        XCTAssertEqual(images.map(\.address), [100])
        XCTAssertFalse(cache.isMainExecutableImage(image))
    }

    func testStop_whenAlreadyStopped_shouldNotStopSourceAgain() {
        // -- Act --
        sut.stop()
        sut.stop()

        // -- Assert --
        XCTAssertEqual(source.stopInvocations, 1)
        XCTAssertNil(sut.cache)
        XCTAssertNil(sut.imageByAddress(100))
        XCTAssertTrue(sut.allImageRecords().isEmpty)
    }

    func testUnchangedRevision_shouldSkipAcquisitionOnHitsMissesAndEnumeration() {
        // -- Arrange --
        sut.stop()
        source.setImages([makeBinaryImage(address: 100)], revision: 42)
        sut.start(false)
        let initialAcquisitions = source.acquireInvocations

        // -- Act --
        _ = sut.imageByAddress(150)
        _ = sut.imageByAddress(999_999)
        let images = sut.allImageRecords()

        // -- Assert --
        XCTAssertEqual(source.acquireInvocations, initialAcquisitions)
        XCTAssertEqual(images.count, 1)
    }

    func testAllImageRecords_whenRevisionChanges_shouldReacquire() {
        // -- Arrange --
        let initialAcquisitions = source.acquireInvocations
        source.setImages([makeBinaryImage(address: 100)], revision: 2)

        // -- Act --
        let images = sut.allImageRecords()

        // -- Assert --
        XCTAssertEqual(source.acquireInvocations, initialAcquisitions + 1)
        XCTAssertEqual(images.count, 1)
    }

    func testAllImageRecords_whenOnlyCountOrArrayAddressChanges_shouldReacquire() {
        // -- Arrange --
        let initialAcquisitions = source.acquireInvocations
        let image = makeBinaryImage(address: 100)
        let countChanged = SentryBinaryImageRevision(changeTimestamp: 1, infoArrayAddress: 0, imageCount: 1)
        let addressChanged = SentryBinaryImageRevision(changeTimestamp: 1, infoArrayAddress: 42, imageCount: 1)

        // -- Act --
        source.setImages([image], revision: countChanged)
        let first = sut.allImageRecords()
        source.setImages([makeBinaryImage(address: 200)], revision: addressChanged)
        let second = sut.allImageRecords()

        // -- Assert --
        XCTAssertEqual(first.map(\.address), [100])
        XCTAssertEqual(second.map(\.address), [200])
        XCTAssertEqual(source.acquireInvocations, initialAcquisitions + 2)
    }

    func testImageByAddress_whenRevisionChanges_shouldReacquireAndFindNewImage() {
        // -- Arrange --
        source.setImages([makeBinaryImage(address: 100)], revision: 2)

        // -- Act --
        let image = sut.imageByAddress(150)

        // -- Assert --
        XCTAssertEqual(image?.name, "Expected Name at 100")
    }

    func testReconcileComplete_whenImageRemovedAndAddressReused_shouldReplaceIdentityAndReuseUnchangedViews() throws {
        // -- Arrange --
        sut.stop()
        source.setImages([
            makeBinaryImage(address: 100, name: "/lib/retained.dylib", uuid: "11111111-1111-1111-1111-111111111111"),
            makeBinaryImage(address: 200, name: "/lib/fixtureA.dylib", uuid: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"),
            makeBinaryImage(address: 300, name: "/lib/unloaded.dylib", uuid: "33333333-3333-3333-3333-333333333333")
        ], revision: 10)
        sut.start(false)
        let retainedBefore = try XCTUnwrap(sut.imageByAddress(150))
        retainedBefore.name = "caller-mutated-name"
        let oldFixtureA = try XCTUnwrap(sut.imageByAddress(250))

        // -- Act --
        source.setImages([
            makeBinaryImage(address: 100, name: "/lib/retained.dylib", uuid: "11111111-1111-1111-1111-111111111111"),
            makeBinaryImage(address: 200, name: "/lib/fixtureB.dylib", uuid: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")
        ], revision: 11)
        let allAfter = sut.allImageRecords()

        // -- Assert --
        XCTAssertEqual(allAfter.map(\.address), [100, 200])
        // Unchanged view is reused (preserving caller mutation while search/identity stays immutable)
        let retainedAfter = try XCTUnwrap(sut.imageByAddress(150))
        XCTAssertTrue(retainedAfter === retainedBefore)
        XCTAssertEqual(retainedAfter.name, "caller-mutated-name")
        XCTAssertEqual(allAfter.first?.name, "/lib/retained.dylib")

        // Replaced address gets a fresh view without mutating the old returned object
        let fixtureBAfter = try XCTUnwrap(sut.imageByAddress(250))
        XCTAssertFalse(fixtureBAfter === oldFixtureA)
        XCTAssertEqual(fixtureBAfter.name, "/lib/fixtureB.dylib")
        XCTAssertEqual(fixtureBAfter.uuid, "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")
        XCTAssertEqual(oldFixtureA.name, "/lib/fixtureA.dylib")

        // Unloaded address is absent
        XCTAssertNil(sut.imageByAddress(350))
    }

    func testReconcileDelta_shouldInsertAppendedRecordAndPreserveExistingViews() throws {
        // -- Arrange --
        sut.stop()
        source.setImages([makeBinaryImage(address: 100)], revision: 1)
        sut.start(false)
        let existingView = try XCTUnwrap(sut.imageByAddress(150))

        // -- Act --
        source.setImages([makeBinaryImage(address: 200)], revision: 2, status: .delta)
        let allAfter = sut.allImageRecords()

        // -- Assert --
        XCTAssertEqual(allAfter.map(\.address), [100, 200])
        XCTAssertTrue(sut.imageByAddress(150) === existingView)
        XCTAssertEqual(sut.imageByAddress(250)?.address, 200)
    }

    func testUnavailableAcquisition_shouldRetainPreviousSnapshot() {
        // -- Arrange --
        sut.stop()
        source.setImages([makeBinaryImage(address: 100)], revision: 1)
        sut.start(false)

        // -- Act --
        source.setImages([], revision: 2, status: .unavailable)
        let images = sut.allImageRecords()

        // -- Assert --
        XCTAssertEqual(images.map(\.address), [100])
    }

    func testCompleteEmptyAcquisition_shouldClearSnapshot() {
        // -- Arrange --
        sut.stop()
        source.setImages([makeBinaryImage(address: 100)], revision: 1)
        sut.start(false)

        // -- Act --
        source.setImages([], revision: 2, status: .complete)
        let images = sut.allImageRecords()

        // -- Assert --
        XCTAssertTrue(images.isEmpty)
    }

    func testPartialAcquisition_shouldMergeWithoutErasingUnvisitedAndLeaveRevisionUnacknowledged() {
        // -- Arrange --
        sut.stop()
        source.setImages([
            makeBinaryImage(address: 100),
            makeBinaryImage(address: 200)
        ], revision: 1)
        sut.start(false)

        // -- Act --
        source.setImages([makeBinaryImage(address: 300)], revision: 2, status: .partial)
        let afterPartial = sut.allImageRecords()
        let acquisitionsAfterPartial = source.acquireInvocations

        // Because partial leaves revision unacknowledged, next read retries even at revision 2.
        source.setImages([makeBinaryImage(address: 100), makeBinaryImage(address: 300)], revision: 2, status: .complete)
        let afterComplete = sut.allImageRecords()

        // -- Assert --
        XCTAssertEqual(afterPartial.map(\.address), [100, 200, 300])
        XCTAssertEqual(source.acquireInvocations, acquisitionsAfterPartial + 1)
        XCTAssertEqual(afterComplete.map(\.address), [100, 300])
    }

    func testImageByAddress_whenZeroSizedOrNearUInt64Max_shouldNotOverflowOrMatch() {
        // -- Arrange --
        sut.stop()
        source.setImages([
            makeBinaryImage(address: 100, size: 0),
            makeBinaryImage(address: UInt64.max - 50, size: 100)
        ], revision: 1)
        sut.start(false)

        // -- Assert --
        XCTAssertNil(sut.imageByAddress(100))
        XCTAssertEqual(sut.imageByAddress(UInt64.max)?.address, UInt64.max - 50)
    }

    func testImageRecordsForAddresses_shouldAcquireOnceAndPreserveOrderAndDuplicates() {
        // -- Arrange --
        sut.stop()
        source.setImages([
            makeBinaryImage(address: 100),
            makeBinaryImage(address: 200)
        ], revision: nil) // Force acquisition on every call.
        sut.start(false)
        let before = source.acquireInvocations

        // -- Act --
        let records = sut.imageRecords(forAddresses: [250, 999, 150, 250])

        // -- Assert --
        XCTAssertEqual(source.acquireInvocations, before + 1)
        XCTAssertEqual(records.map(\.address), [200, 100, 200])
    }

    func testRefresh_whenSourceReturnsDuplicateAddresses_shouldDeduplicateByAddress() throws {
        // -- Arrange --
        source.setImages([
            makeBinaryImage(address: 100, name: "first"),
            makeBinaryImage(address: 100, name: "second")
        ], revision: 2)

        // -- Act --
        _ = sut.allImageRecords()

        // -- Assert --
        let cache = try XCTUnwrap(sut.cache)
        XCTAssertEqual(cache.count, 1)
        XCTAssertEqual(cache.first?.name, "second")
    }

    func testRefresh_whenDebugEnabled_shouldValidateDuplicatedSDK() throws {
        // -- Arrange --
        sut.stop()
        sut.start(true)
        let invocations = Invocations<(imageName: String, imageAddress: UInt64, imageSize: UInt64)>()
        LoadValidator.checkForDuplicatedSDKCallback = { imageName, imageAddress, imageSize in
            invocations.record((imageName, imageAddress, imageSize))
        }

        source.setImages([makeBinaryImage(address: 100, name: "/usr/lib/system.dylib")], revision: 2)

        // -- Act --
        _ = sut.allImageRecords()

        // -- Assert --
        XCTAssertEqual(invocations.count, 1)
        let invocation = try XCTUnwrap(invocations.first)
        XCTAssertEqual(invocation.imageName, "/usr/lib/system.dylib")
        XCTAssertEqual(invocation.imageAddress, 100)
        XCTAssertEqual(invocation.imageSize, 100)
    }

    func testRefresh_whenDebugDisabled_shouldNotValidateDuplicatedSDK() throws {
        // -- Arrange --
        let invocations = Invocations<Void>()
        LoadValidator.checkForDuplicatedSDKCallback = { _, _, _ in invocations.record(()) }

        source.setImages([makeBinaryImage(address: 100, name: "/usr/lib/system.dylib")], revision: 2)

        // -- Act --
        _ = sut.allImageRecords()

        // -- Assert --
        XCTAssertEqual(invocations.count, 0)
        XCTAssertEqual(try XCTUnwrap(sut.cache).count, 1)
    }

    func testRecordFrom_shouldConvertUUIDWithoutSentryCrash() {
        // -- Arrange --
        let uuid: [UInt8] = [
            132, 186, 235, 218, 173, 26, 51, 244,
            179, 93, 138, 69, 245, 218, 243, 34
        ]

        // -- Act --
        let record = "image".withCString { name in
            uuid.withUnsafeBufferPointer { uuidBuffer in
                SentryBinaryImageRecord.from(
                    imageName: name,
                    vmAddress: 100,
                    address: 100,
                    size: 100,
                    uuid: uuidBuffer.baseAddress
                )
            }
        }

        // -- Assert --
        XCTAssertEqual(record?.uuid, "84BAEBDA-AD1A-33F4-B35D-8A45F5DAF322")
    }

    func testRecordFrom_whenNameIsNil_shouldIgnoreImage() {
        // -- Act --
        let record = SentryBinaryImageRecord.from(imageName: nil, vmAddress: 100, address: 100, size: 100, uuid: nil)

        // -- Assert --
        XCTAssertNil(record)
    }

    func testRecordFrom_whenNameIsNotUTF8_shouldIgnoreImage() {
        // -- Arrange --
        let invalidUTF8: [CChar] = [-1, 0]

        // -- Act --
        let record = invalidUTF8.withUnsafeBufferPointer { name in
            SentryBinaryImageRecord.from(
                imageName: name.baseAddress,
                vmAddress: 100,
                address: 100,
                size: 100,
                uuid: nil
            )
        }

        // -- Assert --
        XCTAssertNil(record)
    }

    func testImageByAddress_shouldFindContainingImage() {
        // -- Arrange --
        source.setImages([100, 400, 200, 0].map { makeBinaryImage(address: $0) }, revision: 2)

        // -- Act --
        let images = sut.allImageRecords()

        // -- Assert --
        XCTAssertEqual(images.map(\.address), [0, 100, 200, 400])
        XCTAssertEqual(sut.imageByAddress(150)?.address, 100)
        XCTAssertEqual(sut.imageByAddress(0)?.address, 0)
        XCTAssertEqual(sut.imageByAddress(99)?.address, 0)
        XCTAssertEqual(sut.imageByAddress(200)?.address, 200)
        XCTAssertEqual(sut.imageByAddress(299)?.address, 200)
        XCTAssertEqual(sut.imageByAddress(400)?.address, 400)
        XCTAssertNil(sut.imageByAddress(300))
        XCTAssertNil(sut.imageByAddress(399))
    }

    func testRefresh_whenStoppingAndStartingConcurrently_shouldPublishImagesAfterRestart() {
        // -- Arrange --
        source.setImages([makeBinaryImage(address: 100)], revision: 2)

        // -- Act --
        DispatchQueue.concurrentPerform(iterations: 500) { [self] _ in
            _ = sut.allImageRecords()
            sut.stop()
            sut.start(false)
        }

        // -- Assert --
        XCTAssertEqual(sut.allImageRecords().map(\.address), [100])
    }

    func testRefresh_whenReadingConcurrently_shouldPublishConsistentSnapshots() {
        // -- Act --
        DispatchQueue.concurrentPerform(iterations: 500) { [self] index in
            let address = UInt64(index * 200)
            let images = [makeBinaryImage(address: address), makeBinaryImage(address: address + 100)]
            let revision = SentryBinaryImageRevision(changeTimestamp: UInt64(index + 2), infoArrayAddress: 0, imageCount: 2)
            source.setImages(images, revision: revision)
            let snapshot = sut.allImageRecords()

            // -- Assert --
            XCTAssertEqual(snapshot.count, 2)
            XCTAssertEqual(snapshot.last?.address, snapshot.first.map { $0.address + 100 })
        }
    }
}

private func makeBinaryImage(
    address: UInt64,
    vmAddress: UInt64 = 0,
    name: String? = nil,
    uuid: String? = "84BAEBDA-AD1A-33F4-B35D-8A45F5DAF322",
    size: UInt64 = 100
) -> SentryBinaryImageInfo {
    SentryBinaryImageInfo(
        name: name ?? "Expected Name at \(address)",
        uuid: uuid,
        vmAddress: vmAddress,
        address: address,
        size: size
    )
}
