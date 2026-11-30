// swiftlint:disable missing_docs
#if SWIFT_PACKAGE && !SDK_V10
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

    #if !SDK_V10
    @objc public var enableV3: Bool {
        get { wrapped.enableV3 }
        set { wrapped.enableV3 = newValue }
    }
    #endif // !SDK_V10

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

    @objc public var beforeSendHang: ((SentryObjCEvent, SentryObjCHint) -> SentryObjCEvent?)? {
        get {
            guard let callback = wrapped.beforeSendHang else { return nil }
            return { event, hint in
                callback(event.wrapped, hint.wrapped).map(SentryObjCEvent.init)
            }
        }
        set {
            guard let callback = newValue else {
                wrapped.beforeSendHang = nil
                return
            }
            wrapped.beforeSendHang = { event, hint in
                callback(SentryObjCEvent(event), SentryObjCHint(hint))?.wrapped
            }
        }
    }
}
// swiftlint:enable missing_docs
