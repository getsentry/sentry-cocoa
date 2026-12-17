// swiftlint:disable missing_docs
internal import _SentryPrivate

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
        imageCache.imageRecords(forAddresses: addresses).map(SentryDebugImageProvider.debugMeta(from:))
    }
}
// swiftlint:enable missing_docs
