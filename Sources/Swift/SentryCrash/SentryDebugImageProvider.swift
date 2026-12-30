// swiftlint:disable missing_docs
internal import _SentryPrivate

@_spi(Private) @objc public class SentryDebugImageProvider: NSObject {

    private static let debugImageType = "macho"

    var binaryImageCache: SentryBinaryImageCache = Dependencies.binaryImageCache

    /**
     * Returns a list of debug images that are being referenced by the given frames.
     * This function uses the @c SentryBinaryImageCache which is significantly faster than @c
     * SentryCrashDefaultBinaryImageProvider for retrieving binary image information.
     */
    @objc(getDebugImagesFromCacheForFrames:) public func getDebugImagesFromCacheForFrames(frames: [Frame]) -> [DebugImage] {
        var imageAddresses = Set<String>()
        extractDebugImageAddresses(from: frames, into: &imageAddresses)
        return getDebugImagesForImageAddressesFromCache(imageAddresses: imageAddresses)
    }

    /**
     * Returns a list of debug images that are being referenced in the given threads.
     * This function uses the @c SentryBinaryImageCache which is significantly faster than @c
     * SentryCrashDefaultBinaryImageProvider for retrieving binary image information.
     */
    @objc(getDebugImagesFromCacheForThreads:) public func getDebugImagesFromCacheForThreads(threads: [SentryThread]) -> [DebugImage] {
        var imageAddresses = Set<String>()

        threads.forEach { thread in
            if let frames = thread.stacktrace?.frames {
                extractDebugImageAddresses(from: frames, into: &imageAddresses)
            }
        }

        return getDebugImagesForImageAddressesFromCache(imageAddresses: imageAddresses)
    }

    /// Returns the debug images referenced by the frames of the given threads and exceptions.
    ///
    /// The stack trace of an exception can contain images that no current thread references.
    @objc(getDebugImagesFromCacheForThreads:exceptions:) public func getDebugImagesFromCache(threads: [SentryThread], exceptions: [Exception]) -> [DebugImage] {
        let exceptionFrames = exceptions.flatMap { $0.stacktrace?.frames ?? [] }
        guard !exceptionFrames.isEmpty else {
            return getDebugImagesFromCacheForThreads(threads: threads)
        }
        return getDebugImagesFromCacheForFrames(frames: threads.flatMap { $0.stacktrace?.frames ?? [] } + exceptionFrames)
    }

    /**
     * Returns a list of debug images that are being referenced in the given image addresses.
     * This function uses the @c SentryBinaryImageCache which is significantly faster than @c
     * SentryCrashDefaultBinaryImageProvider for retrieving binary image information.
     */
    @objc(getDebugImagesForImageAddressesFromCache:) public func getDebugImagesForImageAddressesFromCache(imageAddresses: Set<String>) -> [DebugImage] {
        var infos = [SentryBinaryImageInfo]()

        imageAddresses.forEach { imageAddress in
            let imageAddressAsUInt64 = Self.uInt64ForHexAddress(imageAddress)
            if let info = binaryImageCache.imageByAddress(imageAddressAsUInt64) {
                infos.append(info)
            }
        }

        // Sort by address descending to maintain consistent ordering
        infos.sort { $0.address > $1.address }

        return infos.map { debugMeta(from: $0) }
    }

    @objc public func getDebugImagesFromCache() -> [DebugImage] {
        let infos = binaryImageCache.getAllBinaryImages()
        return infos.map { debugMeta(from: $0) }
    }

    private func extractDebugImageAddresses(from frames: [Frame], into set: inout Set<String>) {
        set.formUnion(frames.compactMap { $0.imageAddress })
    }

    private func debugMeta(from info: SentryBinaryImageInfo) -> DebugImage {
        let debugMeta = DebugImage()
        debugMeta.debugID = info.uuid
        debugMeta.type = Self.debugImageType

        if info.vmAddress > 0 {
            debugMeta.imageVmAddress = Self.formatHexAddress(info.vmAddress)
        }
        debugMeta.imageVmAddressRaw = info.vmAddress

        debugMeta.imageAddress = Self.formatHexAddress(info.address)
        debugMeta.imageAddressRaw = info.address
        debugMeta.imageSize = NSNumber(value: info.size)
        debugMeta.codeFile = info.name

        return debugMeta
    }

    private static func formatHexAddress(_ value: UInt64) -> String {
        return String(format: "0x%016llx", value)
    }

    private static func uInt64ForHexAddress(_ hexString: String) -> UInt64 {
        let scanner = Scanner(string: hexString)
        var value: UInt64 = 0
        if scanner.scanHexInt64(&value) {
            return value
        }
        return 0
    }
}
// swiftlint:enable missing_docs
