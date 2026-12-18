// swiftlint:disable missing_docs
internal import Sentry
import Foundation

#if os(iOS) && !SENTRY_NO_UI_FRAMEWORK
import UIKit

@objc(SentryObjCFeedbackForm) public final class SentryObjCFeedbackForm: NSObject {
    @available(iOSApplicationExtension, unavailable)
    @objc public static func viewController() -> UIViewController {
        SentryFeedbackFormController()
    }

    @available(iOSApplicationExtension, unavailable)
    @objc(viewControllerWithScreenshot:)
    public static func viewController(screenshot: UIImage?) -> UIViewController {
        SentryFeedbackFormController(screenshot: screenshot)
    }

    @available(iOSApplicationExtension, unavailable)
    @objc(viewControllerWithConfigure:)
    public static func viewController(
        configure: ((SentryObjCFeedbackConfiguration) -> Void)?
    ) -> UIViewController {
        SentryFeedbackFormController(configure: wrappedConfigure(configure))
    }

    @available(iOSApplicationExtension, unavailable)
    @objc(viewControllerWithScreenshot:configure:)
    public static func viewController(
        screenshot: UIImage?,
        configure: ((SentryObjCFeedbackConfiguration) -> Void)?
    ) -> UIViewController {
        SentryFeedbackFormController(screenshot: screenshot, configure: wrappedConfigure(configure))
    }

    private static func wrappedConfigure(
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
