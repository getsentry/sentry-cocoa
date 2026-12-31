@_spi(Private) @testable import Sentry
#if !SWIFT_PACKAGE || SENTRY_PACKAGE_TEST_FIXTURES
internal import KSCrashRecordingCore
#endif
import Darwin
import MachO
import XCTest

final class SentryKSCrashBinaryImageProviderTests: XCTestCase {
    private typealias ImageList = SentryKSCrash.BinaryImageSource.ImageList
    private var sut: SentryBinaryImageCache!

    override func setUp() {
        super.setUp()
        sut = SentryBinaryImageCache(source: SentryKSCrash.BinaryImageSource(), processInfoWrapper: ProcessInfo.processInfo)
    }

    override func tearDown() {
        sut.stop()
        sut = nil
        super.tearDown()
    }

    func testImageList_whenAddressAndPathPointerAreReusedWithDifferentUUID_shouldRequireFullScan() {
        // -- Arrange --
        var image = dyld_image_info()
        image.imageLoadAddress = _dyld_get_image_header(0)
        image.imageFilePath = _dyld_get_image_name(0)

        var original = dyld_uuid_info()
        original.imageLoadAddress = image.imageLoadAddress
        original.imageUUID.0 = 1

        var replacement = original
        replacement.imageUUID.0 = 2

        let previous = ImageList(images: [image], uuids: [original])

        // -- Act --
        let replaced = ImageList(images: [image], uuids: [replacement])
        let replacedAndAppended = ImageList(images: [image, dyld_image_info()], uuids: [replacement, dyld_uuid_info()])

        // -- Assert --
        XCTAssertFalse(replaced.extends(previous))
        XCTAssertFalse(replacedAndAppended.extends(previous))
    }

    func testImageList_whenImagesAreAppended_shouldRequireBothPrefixes() {
        // -- Arrange --
        let image = dyld_image_info()
        var other = image
        other.imageFileModDate = 1
        let uuid = dyld_uuid_info()
        let previous = ImageList(images: [image], uuids: [uuid])

        // -- Act --
        let appended = ImageList(images: [image, other], uuids: [uuid, dyld_uuid_info()])
        let sharedCacheLoad = ImageList(images: [image, other], uuids: [uuid])
        let reordered = ImageList(images: [other, image], uuids: [uuid])
        let unreadable = ImageList(images: [image], uuids: nil)

        // -- Assert --
        XCTAssertTrue(appended.extends(previous))
        XCTAssertTrue(sharedCacheLoad.extends(previous))
        XCTAssertFalse(previous.extends(appended))
        XCTAssertFalse(reordered.extends(previous))
        XCTAssertFalse(unreadable.extends(previous))
        XCTAssertFalse(appended.extends(unreadable))
    }

    func testStart_shouldPublishKSCrashBinaryImages() throws {
        // -- Act --
        sut.start(false)

        // -- Assert --
        let images = try XCTUnwrap(sut.cache)
        XCTAssertFalse(images.isEmpty)
        XCTAssertTrue(images.allSatisfy { !$0.name.isEmpty })
        XCTAssertTrue(images.allSatisfy { $0.address > 0 })
    }

    func testStart_shouldIncludeDyld() throws {
        // -- Act --
        sut.start(false)

        // -- Assert --
        let images = try XCTUnwrap(sut.cache)
        XCTAssertTrue(images.contains { $0.name == "/usr/lib/dyld" })
    }

    func testRefresh_shouldNotDuplicateImages() throws {
        // -- Arrange --
        sut.start(false)
        let initialImages = try XCTUnwrap(sut.cache)

        // -- Act --
        let refreshedImages = sut.allImageRecords()

        // -- Assert --
        XCTAssertEqual(refreshedImages.count, initialImages.count)
        XCTAssertEqual(Set(refreshedImages.map(\.address)).count, refreshedImages.count)
    }

    func testImageByAddress_shouldFindKSCrashImage() throws {
        // -- Arrange --
        sut.start(false)
        let image = try XCTUnwrap(sut.cache?.first)

        // -- Act --
        let result = sut.imageByAddress(image.address)

        // -- Assert --
        XCTAssertEqual(result?.address, image.address)
    }

#if !SWIFT_PACKAGE || SENTRY_PACKAGE_TEST_FIXTURES
    // Both test routes embed this pure-C framework without linking it at launch.
    // A real dyld unload between header acquisition and metadata extraction must not crash.
    // The pre-extraction hook closes the last reference: the unload is real, only its timing is controlled.
    func testRefresh_whenImageUnloadsBeforeExtraction_shouldNotCrash() throws {
        // -- Arrange --
        let frameworks = try XCTUnwrap(Bundle(for: Self.self).privateFrameworksURL)
        let library = frameworks.appendingPathComponent("SentryUnloadingImage.framework/SentryUnloadingImage")
        for index in 0..<_dyld_image_count() {
            guard let name = _dyld_get_image_name(index) else { continue }
            guard !String(cString: name).hasSuffix("/SentryUnloadingImage.framework/SentryUnloadingImage") else {
                XCTFail("Invalid test setup: SentryUnloadingImage must be embedded but not linked or already loaded. dlopen must acquire its only reference")
                return
            }
        }
        
        let handle = try XCTUnwrap(dlopen(library.path, RTLD_NOW | RTLD_LOCAL), loaderError())

        var didClose = false
        defer {
            if !didClose { dlclose(handle) }
            // The native caches can still reference borrowed fixture pointers. Ensure we isolate following tests.
            ksdl_resetCache()
            ksdl_init()
        }

        let symbol = try XCTUnwrap(dlsym(handle, "sentry_unloadable_image"), loaderError())

        var info = Dl_info()
        XCTAssertNotEqual(dladdr(symbol, &info), 0)
        let header = UInt64(UInt(bitPattern: try XCTUnwrap(info.dli_fbase)))
        let imagePath = String(cString: try XCTUnwrap(info.dli_fname))
        var closeResult: Int32?
        var wasUnreadable: Bool?
        var activeHandle: UnsafeMutableRawPointer? = handle
        let source = SentryKSCrash.BinaryImageSource { address in
            if address == header, let handleToClose = activeHandle {
                activeHandle = nil
                closeResult = dlclose(handleToClose)
                wasUnreadable = !Self.isReadable(address)
            }
        }
        source.start()
        defer { source.stop() }

        // -- Act --
        let acquisition = source.acquireImages()
        didClose = closeResult != nil

        // -- Assert --
        XCTAssertEqual(closeResult, 0, loaderError())
        XCTAssertEqual(wasUnreadable, true, "The header must be unreadable before extraction")

        // A record for the unloaded image must contain metadata copied before the unload.
        if let image = acquisition.records.first(where: { $0.address == header }) {
            XCTAssertEqual(image.name, imagePath)
            XCTAssertNotNil(image.uuid)
        }
    }

    func testDynamicLoadAndUnload_shouldDiscoverAndEvictImage() throws {
        // -- Arrange --
        let frameworks = try XCTUnwrap(Bundle(for: Self.self).privateFrameworksURL)
        let library = frameworks.appendingPathComponent("SentryUnloadingImage.framework/SentryUnloadingImage")
        for index in 0..<_dyld_image_count() {
            guard let name = _dyld_get_image_name(index) else { continue }
            guard !String(cString: name).hasSuffix("/SentryUnloadingImage.framework/SentryUnloadingImage") else {
                XCTFail("Invalid test setup: SentryUnloadingImage must not be loaded before dlopen")
                return
            }
        }

        sut.start(false)
        XCTAssertFalse(sut.allImageRecords().contains { $0.name.hasSuffix("/SentryUnloadingImage") })

        let handle = try XCTUnwrap(dlopen(library.path, RTLD_NOW | RTLD_LOCAL), loaderError())
        var isClosed = false
        defer {
            if !isClosed { dlclose(handle) }
            ksdl_resetCache()
            ksdl_init()
        }

        let symbol = try XCTUnwrap(dlsym(handle, "sentry_unloadable_image"), loaderError())
        let symbolAddress = UInt64(UInt(bitPattern: symbol))
        var info = Dl_info()
        XCTAssertNotEqual(dladdr(symbol, &info), 0)
        let header = UInt64(UInt(bitPattern: try XCTUnwrap(info.dli_fbase)))
        let imagePath = String(cString: try XCTUnwrap(info.dli_fname))

        // -- Act & Assert (live load via delta path) --
        let loaded = try XCTUnwrap(sut.imageByAddress(symbolAddress))
        XCTAssertEqual(loaded.address, header)
        XCTAssertEqual(loaded.name, imagePath)
        XCTAssertNotNil(loaded.uuid)

        // -- Act & Assert (live unload eviction) --
        XCTAssertEqual(dlclose(handle), 0, loaderError())
        isClosed = true
        XCTAssertFalse(Self.isReadable(header), "The header must be unreadable after dlclose")

        let afterUnload = sut.allImageRecords()
        XCTAssertFalse(afterUnload.contains { $0.address == header || $0.name == imagePath })
        XCTAssertNil(sut.imageByAddress(symbolAddress))
    }

    // On physical iOS the executable range can stay reserved with VM_PROT_NONE after dlclose.
    // Test readability rather than assuming the address is free for reuse.
    // https://github.com/apple-oss-distributions/xnu/blob/xnu-12377.1.9/osfmk/vm/vm_map.c#L9041-L9071
    private static func isReadable(_ address: UInt64) -> Bool {
        var word: UInt32 = 0
        var copied: vm_size_t = 0
        let result = withUnsafeMutablePointer(to: &word) {
            vm_read_overwrite(
                mach_task_self_, vm_address_t(address), vm_size_t(MemoryLayout<UInt32>.size),
                vm_address_t(UInt(bitPattern: $0)), &copied
            )
        }
        
        return result == KERN_SUCCESS && copied == vm_size_t(MemoryLayout<UInt32>.size)
    }

    private func loaderError() -> String {
        dlerror().map { String(cString: $0) } ?? "No dyld error"
    }
#endif // !SWIFT_PACKAGE || SENTRY_PACKAGE_TEST_FIXTURES

#if os(iOS) && !targetEnvironment(macCatalyst)
    func testImageByAddress_shouldRefreshAfterDynamicImageLoad() throws {
        // -- Arrange --
        sut.start(false)
        let initialImages = sut.allImageRecords()
        let candidates = [
            (path: "/System/Library/Frameworks/EventKit.framework/EventKit", marker: "EventKit.framework/EventKit"),
            (path: "/System/Library/Frameworks/MapKit.framework/MapKit", marker: "MapKit.framework/MapKit"),
            (path: "/System/Library/Frameworks/PDFKit.framework/PDFKit", marker: "PDFKit.framework/PDFKit"),
            (path: "/System/Library/Frameworks/GameplayKit.framework/GameplayKit", marker: "GameplayKit.framework/GameplayKit"),
            (path: "/usr/lib/libbz2.dylib", marker: "libbz2")
        ]

        for candidate in candidates where !initialImages.contains(where: { $0.name.contains(candidate.marker) }) {
            guard let handle = dlopen(candidate.path, RTLD_NOW | RTLD_LOCAL) else { continue }
            guard let header = imageHeader(containing: candidate.marker) else {
                dlclose(handle)
                continue
            }

            // -- Act --
            let image = sut.imageByAddress(UInt64(UInt(bitPattern: header)))
            dlclose(handle)

            // -- Assert --
            let loadedImage = try XCTUnwrap(image)
            XCTAssertTrue(loadedImage.name.contains(candidate.marker))
            return
        }

        XCTFail("Expected an unloaded dynamic-image fixture to be available")
    }

    private func imageHeader(containing marker: String) -> UnsafePointer<mach_header>? {
        for index in 0..<_dyld_image_count() {
            guard let name = _dyld_get_image_name(index) else { continue }
            if String(cString: name).contains(marker) {
                return _dyld_get_image_header(index)
            }
        }
        return nil
    }
#endif // os(iOS) && !targetEnvironment(macCatalyst)
}
