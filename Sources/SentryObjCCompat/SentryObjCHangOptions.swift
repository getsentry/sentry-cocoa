// swiftlint:disable missing_docs
#if SWIFT_PACKAGE
internal import SentrySwift
#else
internal import Sentry
#endif
import Foundation

@objc(SentryObjCHangOptions) public final class SentryObjCHangOptions: NSObject {
    private let owner: SentryExperimentalOptions

    internal init(owner: SentryExperimentalOptions) {
        self.owner = owner
    }

    @objc public override init() {
        self.owner = SentryExperimentalOptions()
    }

    @objc public var enableV3: Bool {
        get { owner.hangs.enableV3 }
        set { owner.hangs.enableV3 = newValue }
    }

    @objc public var profilingThreshold: SentryObjCDuration {
        get { SentryObjCDuration(owner.hangs.profilingThreshold) }
        set { owner.hangs.profilingThreshold = newValue.wrapped.value }
    }

    @objc public var profilingSampleInterval: SentryObjCDuration {
        get { SentryObjCDuration(owner.hangs.profilingSampleInterval) }
        set { owner.hangs.profilingSampleInterval = newValue.wrapped.value }
    }

    @objc public var reportingThreshold: SentryObjCDuration {
        get { SentryObjCDuration(owner.hangs.reportingThreshold) }
        set { owner.hangs.reportingThreshold = newValue.wrapped.value }
    }

    @objc public var profilingMaxDuration: SentryObjCDuration {
        get { SentryObjCDuration(owner.hangs.profilingMaxDuration) }
        set { owner.hangs.profilingMaxDuration = newValue.wrapped.value }
    }

}
// swiftlint:enable missing_docs
