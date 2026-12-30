// swiftlint:disable missing_docs
internal import Sentry
import Foundation

@objc(SentryObjCInternalStacktraceApi) public final class SentryObjCInternalStacktraceApi: NSObject {
    private let wrapped: Box<SentryInternalStacktraceApi>

    internal init(_ wrapped: SentryInternalStacktraceApi) {
        self.wrapped = Box(wrapped)
    }

    @objc public func stacktraceFromReturnAddresses(_ addresses: [NSNumber]) -> SentryObjCStacktrace? {
        wrapped.value.fromReturnAddresses(addresses.map(\.uint64Value)).map { SentryObjCStacktrace($0) }
    }
}
// swiftlint:enable missing_docs
