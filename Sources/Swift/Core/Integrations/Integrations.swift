// swiftlint:disable missing_docs
internal import _SentryPrivate

// We cannot expose `SwiftIntegration` to objc due to the associated type, so we have this base integration protocol
@_spi(Private) @objc public protocol SentryIntegrationProtocol: NSObjectProtocol {

    // Uninstalls the integration
    func uninstall()
}

// This protocol allows injecting the dependencies in a way that does not
// require the Integration to depend on SentryDependencyContainer.
protocol SwiftIntegration: SentryIntegrationProtocol {
    // The dependencies required for the integration. The easiest way to satisfy this requirement when migrating from ObjC
    // is to define it as `SentryDependencyContainer` with a typealias. However, a generic Swift class that has a protocol
    // constraint on the `Dependencies` type can make it easier to test and to use without a direct dependency on all
    // of `SentryDependencyContainer`.
    associatedtype Dependencies

    // The initializer is failable, return nil if the integration was not installed, for example when the options that enable the integration is not enabled.
    init?(with options: Options, dependencies: Dependencies)

    // Name of the integration that is used by `SentrySdkInfo`
    static var name: String { get }
}

// Type erases the `Integration` so that it can be stored in an array and used for `addInstalledIntegration`
struct AnyIntegration {
    let install: (Options, SentryDependencyContainer) -> SentryIntegrationProtocol?
    let name: String

    init<I: SwiftIntegration>(_ integration: I.Type) where I.Dependencies == SentryDependencyContainer {
        name = I.name
        install = {
            integration.init(with: $0, dependencies: $1)
        }
    }

    init(
        name: String,
        install: @escaping (Options, SentryDependencyContainer) -> SentryIntegrationProtocol?
    ) {
        self.name = name
        self.install = install
    }

#if !SDK_V10
    static let sentryCrashV9 = AnyIntegration(
        name: "SentryCrashIntegration",
        install: SentryCrashV9Backend.installIntegration
    )
#endif
}

// Bridges to ObjC code to trigger installing the integrations
@_spi(Private) @objc public final class SentrySwiftIntegrationInstaller: NSObject {
    @objc public class func install(with options: Options) {
        install(defaultIntegrations, with: options, dependencies: SentryDependencyContainer.sharedInstance())
    }

    /// Installs the integrations in the given order, after what must be in place before the first
    /// of them is created.
    static func install(_ integrations: [AnyIntegration], with options: Options, dependencies: SentryDependencyContainer) {
        // Before any integration is installed, so the orchestrator knows which reports to hold
        // before the first source reports, in whichever order the integrations install.
        dependencies.eventSourceOrchestrator.start(with: options)
        let eventSourceCoordinator = dependencies.eventSourceCoordinator
        // A report that is still held is a fatal event this launch sends, like a crash or a
        // watchdog termination an integration detects. Without this, the SDK reports that the
        // last run didn't crash and then sends a fatal event without the callbacks for it. Only
        // checks that the file exists, because this is usually the main thread.
        if eventSourceCoordinator?.hasHeldReport == true {
            SentrySDKInternal.fatalDetected = true
        }

        integrations.forEach { anyIntegration in
            guard let integration = anyIntegration.install(options, dependencies) else { return }

            SentrySDKInternal.currentHub().addInstalledIntegration(integration, name: anyIntegration.name)
        }

        // A fatal report a previous launch held is sent at every start, whichever integrations
        // are installed now. Otherwise it stays on disk when this launch neither holds reports
        // nor reports a fatal run. Off the calling thread, which is usually the main thread.
        dependencies.dispatchQueueWrapper.dispatchAsync {
            eventSourceCoordinator?.sendHeldReportOfPreviousLaunch()
        }
    }

    // swiftlint:disable:next function_body_length
    private static var defaultIntegrations: [AnyIntegration] {
        // The order of integrations here is important.
        // SentryCrashIntegration needs to be initialized before SentryAutoSessionTrackingIntegration.
        // And SentrySessionReplayIntegration before SentryCrashIntegration.
        var integrations: [AnyIntegration] = [
            .init(SwiftAsyncIntegration.self)
        ]

        #if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        integrations.append(.init(SentrySessionReplayIntegration.self))
        #endif

        #if SDK_V10
        integrations.append(.init(SentryKSCrash.Integration.self))
        #else
        integrations.append(.sentryCrashV9)
        #endif

        integrations.append(contentsOf: [
            .init(SentryAutoSessionTrackingIntegration.self),
            .init(SentryNetworkTrackingIntegration.self)
        ])

        #if !SDK_V10
        integrations.append(.init(SentryHangTrackerIntegrationObjC.self))
        #endif
        integrations.append(.init(SentryHangTrackingV3Integration<SentryDependencyContainer>.self))

        integrations.append(contentsOf: [
            .init(SentryAutoBreadcrumbTrackingIntegration.self),
            .init(SentryMetricsIntegration.self),
            .init(SentryCoreDataTrackingIntegration.self),
            .init(SentryFileIOTrackingIntegration.self)
        ])

        #if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        integrations.append(.init(SentryAppStartTrackingIntegration.self))
        integrations.append(.init(SentryPerformanceTrackingIntegration.self))
        integrations.append(.init(SentryFramesTrackingIntegration.self))
        integrations.append(.init(SentryWatchdogTerminationTrackingIntegration.self))
        integrations.append(.init(SentryUIEventTrackingIntegration.self))
        #endif

        #if os(iOS) && !SENTRY_NO_UI_FRAMEWORK
        integrations.append(.init(UserFeedbackIntegration.self))
        #endif

        #if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        integrations.append(.init(SentryScreenshotIntegration.self))
        #endif

        #if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        integrations.append(.init(SentryViewHierarchyIntegration.self))
        #endif

        #if os(iOS) || os(macOS) || os(visionOS)
        integrations.append(.init(SentryMetricKitIntegration.self))
        #endif

        #if canImport(WebKit) && (os(iOS) || os(macOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        integrations.append(.init(SentryWebViewTracePropagationIntegration.self))
        #endif

        return integrations
    }
}
// swiftlint:enable missing_docs
