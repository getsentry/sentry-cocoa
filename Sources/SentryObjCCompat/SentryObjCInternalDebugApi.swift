// swiftlint:disable missing_docs
internal import Sentry
import Foundation

@objc(SentryObjCInternalDebugApi) public final class SentryObjCInternalDebugApi: NSObject {
    internal let wrapped: Box<SentryInternalDebugApi>

    internal init(_ wrapped: SentryInternalDebugApi) {
        self.wrapped = Box(wrapped)
    }

    @objc public var images: [SentryObjCDebugImage] {
        wrapped.value.images.map { SentryObjCDebugImage($0) }
    }

    @objc public func imagesForAddresses(_ addresses: [NSNumber]) -> [SentryObjCDebugImage] {
        let uint64Addresses = addresses.map { $0.uint64Value }
        return wrapped.value.images(forAddresses: uint64Addresses).map { SentryObjCDebugImage($0) }
    }
}
// swiftlint:enable missing_docs
