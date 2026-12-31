// swiftlint:disable missing_docs
internal import Sentry
import Foundation

#if os(iOS) && !SENTRY_NO_UI_FRAMEWORK
import UIKit

@objc(SentryObjCFeedbackApi) public final class SentryObjCFeedbackApi: NSObject {
    internal let wrapped: SentryFeedbackAPI

    internal init(_ wrapped: SentryFeedbackAPI) {
        self.wrapped = wrapped
    }

    @available(iOSApplicationExtension, unavailable)
    @objc public func show() {
        wrapped.show()
    }

    @available(iOSApplicationExtension, unavailable)
    @objc(showWithScreenshot:)
    public func show(screenshot: UIImage?) {
        wrapped.show(screenshot: screenshot)
    }

    @available(iOSApplicationExtension, unavailable)
    @objc(showWithConfigure:)
    public func show(configure: ((SentryObjCFeedbackConfiguration) -> Void)?) {
        wrapped.show(configure: wrappedConfigure(configure))
    }

    @available(iOSApplicationExtension, unavailable)
    @objc(showWithScreenshot:configure:)
    public func show(screenshot: UIImage?, configure: ((SentryObjCFeedbackConfiguration) -> Void)?) {
        wrapped.show(screenshot: screenshot, configure: wrappedConfigure(configure))
    }

    @available(iOSApplicationExtension, unavailable)
    @objc public func enableOnShake() {
        wrapped.enableOnShake()
    }

    @available(iOSApplicationExtension, unavailable)
    @objc public func disableOnShake() {
        wrapped.disableOnShake()
    }

    private func wrappedConfigure(
        _ configure: ((SentryObjCFeedbackConfiguration) -> Void)?
    ) -> SentryFeedbackConfigurationCallback? {
        guard let configure = configure else { return nil }
        return { configuration in
            configure(SentryObjCFeedbackConfiguration(configuration))
        }
    }
}
#endif

// swiftlint:enable missing_docs
