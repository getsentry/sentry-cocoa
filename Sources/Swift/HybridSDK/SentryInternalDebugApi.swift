// swiftlint:disable missing_docs
internal import _SentryPrivate
import Foundation

/// Provides access to debug images for symbolication.
public struct SentryInternalDebugApi {

    private let imageProvider: SentryDebugImageProvider
    private let imageCache: SentryBinaryImageCache

    typealias Dependencies = DebugImageProvider & BinaryImageCacheProvider

    init(provider: any Dependencies) {
        self.imageProvider = provider.debugImageProvider
        self.imageCache = provider.binaryImageCache
    }

    /// All debug images currently loaded by the process.
    public var images: [DebugImage] {
        imageProvider.getDebugImagesFromCache()
    }

    /// Debug images for the given raw memory addresses.
    public func images(forAddresses addresses: [UInt64]) -> [DebugImage] {
        imageCache.imageRecords(forAddresses: addresses).map { record in
            let debugMeta = DebugImage()
            debugMeta.imageAddress = String(format: "0x%016llx", record.address)
            debugMeta.imageAddressRaw = record.address
            if record.vmAddress > 0 {
                debugMeta.imageVmAddress = String(format: "0x%016llx", record.vmAddress)
            }
            debugMeta.imageVmAddressRaw = record.vmAddress
            debugMeta.imageSize = NSNumber(value: record.size)
            debugMeta.codeFile = record.name
            debugMeta.type = "macho"
            if let uuid = record.uuid {
                debugMeta.debugID = uuid
            }
            return debugMeta
        }
    }
}
// swiftlint:enable missing_docs
