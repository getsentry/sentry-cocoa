// swiftlint:disable missing_docs
internal import Sentry
import Foundation

@objc(SentryObjCExperimentalOptions) public final class SentryObjCExperimentalOptions: NSObject {
    internal let wrapped: SentryExperimentalOptions

    internal init(_ wrapped: SentryExperimentalOptions) {
        self.wrapped = wrapped
    }

    @objc public override init() {
        self.wrapped = SentryExperimentalOptions()
    }

    @objc public var enableNewURLLoaderSwizzling: Bool {
        get { wrapped.enableNewURLLoaderSwizzling }
        set { wrapped.enableNewURLLoaderSwizzling = newValue }
    }
}

// swiftlint:enable missing_docs
