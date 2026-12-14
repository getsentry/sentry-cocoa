internal import _SentryPrivate
import Foundation

typealias SentryHangTrackingV3IntegrationDependencies = AppHangTrackerProvider & ApplicationProvider & ExtensionDetectorProvider & NotificationCenterProvider & DispatchQueueWrapperProvider

/// Observes main run-loop delays while the app is active, or for the SDK lifetime on headless macOS.
/// The SDK installs and uninstalls this integration on the main thread.
final class SentryHangTrackingV3Integration<Dependencies: SentryHangTrackingV3IntegrationDependencies>: NSObject, SwiftIntegration {
    static var name: String { "SentryHangTrackingV3Integration" }

    private let appHangTracker: SentryAppHangTracker
    private let notificationCenter: SentryNSNotificationCenterWrapper
    private let dispatchQueueWrapper: SentryDispatchQueueWrapper
    private let profilingThreshold: SentryDuration
    private let reportingThreshold: SentryDuration
    private var subscription: SentryAppHangTrackerObserverToken?
    private var isInstalled = true

    init?(with options: Options, dependencies: Dependencies) {
        guard options.experimental.hangs.enableV3 else { return nil }
        if let identifier = dependencies.extensionDetector.getExtensionPointIdentifier(), identifier.isDisabledExtensionPointIdentifier {
            SentrySDKLog.debug("Not enabling V3 app hang tracking for extension: \(identifier)")
            return nil
        }

        appHangTracker = dependencies.appHangTracker
        notificationCenter = dependencies.notificationCenterWrapper
        dispatchQueueWrapper = dependencies.dispatchQueueWrapper
        profilingThreshold = options.experimental.hangs.profilingThreshold
        reportingThreshold = options.experimental.hangs.reportingThreshold
        super.init()

        #if (os(iOS) || os(tvOS) || os(visionOS) || os(macOS)) && !SENTRY_NO_UI_FRAMEWORK
        notificationCenter.addObserver(self, selector: #selector(didBecomeActive), name: Application.didBecomeActiveNotification, object: nil)
        notificationCenter.addObserver(self, selector: #selector(willResignActive), name: Application.willResignActiveNotification, object: nil)
        notificationCenter.addObserver(self, selector: #selector(willResignActive), name: Application.willTerminateNotification, object: nil)
        if dependencies.application()?.mainThread_isActive == true {
            startObserving()
        }
        #elseif os(macOS)
        // A CLI can drive the main run loop without posting AppKit lifecycle notifications.
        startObserving()
        #endif
    }

    func uninstall() {
        guard isInstalled else { return }
        isInstalled = false
        notificationCenter.removeObserver(self, name: nil, object: nil)
        stopObserving()
    }

    deinit {
        // Replacing the SDK hub can release this integration without calling uninstall().
        notificationCenter.removeObserver(self, name: nil, object: nil)
        if let subscription {
            dispatchQueueWrapper.dispatchAsyncOnMainQueueIfNotMainThread { [appHangTracker] in
                appHangTracker.removeObserver(token: subscription)
            }
        }
    }

    @objc private func didBecomeActive() {
        dispatchQueueWrapper.dispatchAsyncOnMainQueueIfNotMainThread { [weak self] in
            self?.startObserving()
        }
    }

    @objc private func willResignActive() {
        dispatchQueueWrapper.dispatchAsyncOnMainQueueIfNotMainThread { [weak self] in
            self?.stopObserving()
        }
    }

    private func startObserving() {
        guard isInstalled, subscription == nil else { return }
        subscription = appHangTracker.addObserver(
            profilingThreshold: profilingThreshold,
            reportingThreshold: reportingThreshold
        ) { episode in
            SentrySDKLog.debug("V3 app hang \(episode.outcome): \(episode.duration.timeInterval)s, sampling eligible: \(episode.isSamplingEligible), reporting eligible: \(episode.isReportingEligible)")
        }
    }

    private func stopObserving() {
        guard let token = subscription else { return }
        subscription = nil
        appHangTracker.removeObserver(token: token)
    }
}
