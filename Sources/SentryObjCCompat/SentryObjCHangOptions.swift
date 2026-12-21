// swiftlint:disable missing_docs
#if SWIFT_PACKAGE
internal import SentrySwift
#else
internal import Sentry
#endif
import Foundation

@objc(SentryObjCHangOptions) public final class SentryObjCHangOptions: NSObject {
    internal let wrapped: SentryHangOptions

    internal init(_ wrapped: SentryHangOptions) {
        self.wrapped = wrapped
    }

    @objc public override init() {
        self.wrapped = SentryHangOptions()
    }

    @objc public var enableV3: Bool {
        get { wrapped.enableV3 }
        set { wrapped.enableV3 = newValue }
    }

    @objc public var profilingThreshold: SentryObjCDuration {
        get { SentryObjCDuration(wrapped.profilingThreshold) }
        set { wrapped.profilingThreshold = newValue.wrapped.value }
    }

    @objc public var profilingSampleInterval: SentryObjCDuration {
        get { SentryObjCDuration(wrapped.profilingSampleInterval) }
        set { wrapped.profilingSampleInterval = newValue.wrapped.value }
    }

    @objc public var reportingThreshold: SentryObjCDuration {
        get { SentryObjCDuration(wrapped.reportingThreshold) }
        set { wrapped.reportingThreshold = newValue.wrapped.value }
    }

    @objc public var profilingMaxDuration: SentryObjCDuration {
        get { SentryObjCDuration(wrapped.profilingMaxDuration) }
        set { wrapped.profilingMaxDuration = newValue.wrapped.value }
    }

}
// swiftlint:enable missing_docs
