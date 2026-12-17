internal import _SentryPrivate

#if os(iOS) && !SENTRY_NO_UI_FRAMEWORK

protocol ScreenshotSourceProvider {
    var screenshotSource: SentryScreenshotSource? { get }
}

typealias FeedbackIntegrationProvider = ScreenshotSourceProvider

final class FeedbackIntegration<Dependencies: FeedbackIntegrationProvider>: NSObject, SwiftIntegration {

    let driver: SentryFeedbackIntegrationDriver

    init?(with options: Options, dependencies: Dependencies) {
        guard let configuration = options.feedbackConfiguration else {
            return nil
        }

        // The screenshot source is coupled to the options, but due to the dependency container being
        // tightly to the options anyways, it was decided to not pass it to the container.
        guard let screenshotSource = dependencies.screenshotSource else {
            return nil
        }

        driver = SentryFeedbackIntegrationDriver(
            configuration: configuration,
            screenshotSource: screenshotSource
        )
    }

    func uninstall() { /* Empty on purpose. Nothing to uninstall. */ }
    
    static var name: String {
        "SentryFeedbackIntegration"
    }
}

#endif
