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

    /**
     * Returns a list of debug images that are being referenced in the given image addresses.
     * This function uses the @c SentryBinaryImageCache which is significantly faster than @c
     * SentryCrashDefaultBinaryImageProvider for retrieving binary image information.
     */
    @objc(getDebugImagesForImageAddressesFromCache:) public func getDebugImagesForImageAddressesFromCache(imageAddresses: Set<String>) -> [DebugImage] {
        var records = binaryImageCache.imageRecords(
            forAddresses: imageAddresses.map(Self.uInt64ForHexAddress)
        )

        // Sort by address descending to maintain consistent ordering
        records.sort { $0.address > $1.address }

        return records.map { debugMeta(from: $0) }
    }

    @objc public func getDebugImagesFromCache() -> [DebugImage] {
        let records = binaryImageCache.allImageRecords()
        return records.map { debugMeta(from: $0) }
    }

    private func extractDebugImageAddresses(from frames: [Frame], into set: inout Set<String>) {
        set.formUnion(frames.compactMap { $0.imageAddress })
    }

    private func debugMeta(from record: SentryBinaryImageRecord) -> DebugImage {
        let debugMeta = DebugImage()
        debugMeta.debugID = record.uuid
        debugMeta.type = Self.debugImageType

        if record.vmAddress > 0 {
            debugMeta.imageVmAddress = Self.formatHexAddress(record.vmAddress)
        }
        debugMeta.imageVmAddressRaw = record.vmAddress

        debugMeta.imageAddress = Self.formatHexAddress(record.address)
        debugMeta.imageAddressRaw = record.address
        debugMeta.imageSize = NSNumber(value: record.size)
        debugMeta.codeFile = record.name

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
