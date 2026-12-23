internal import _SentryPrivate
import Foundation
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
import UIKit
#endif

typealias SentryHangTrackingV3IntegrationDependencies = AppHangTrackerProvider & ApplicationProvider & ExtensionDetectorProvider & NotificationCenterProvider & DispatchQueueWrapperProvider & AppHangStoreProvider & AppStateManagerProvider & DateProviderProvider

/// Observes main run-loop delays while the app is active, or for the SDK lifetime on headless macOS.
/// The SDK installs and uninstalls this integration on the main thread.
final class SentryHangTrackingV3Integration<Dependencies: SentryHangTrackingV3IntegrationDependencies>: NSObject, SwiftIntegration {
    static var name: String { "SentryHangTrackingV3Integration" }

    private let appHangTracker: SentryAppHangTracker
    private let appStateManager: SentryAppStateManager
    private let notificationCenter: SentryNSNotificationCenterWrapper
    private let dispatchQueueWrapper: SentryDispatchQueueWrapper
    private var observerToken: SentryAppHangTrackerObserverToken?
    private var isActive = false
    private var isInstalled = true

    init?(with options: Options, dependencies: Dependencies) {
        guard options.experimental.hangs.enableV3 else { return nil }
        if let identifier = dependencies.extensionDetector.getExtensionPointIdentifier(), identifier.isDisabledExtensionPointIdentifier {
            SentrySDKLog.debug("Not enabling V3 app hang tracking for extension: \(identifier)")
            return nil
        }

        guard let appHangStore = dependencies.appHangStore else {
            SentrySDKLog.fatal("App hang store is not available")
            return nil
        }

        appHangTracker = dependencies.appHangTracker
        appStateManager = dependencies.appStateManager
        notificationCenter = dependencies.notificationCenterWrapper
        dispatchQueueWrapper = dependencies.dispatchQueueWrapper
        super.init()

        appHangStore.restoreReports(now: dependencies.dateProvider.date())

        #if (os(iOS) || os(tvOS) || os(visionOS) || os(macOS)) && !SENTRY_NO_UI_FRAMEWORK
        notificationCenter.addObserver(self, selector: #selector(didBecomeActive), name: Application.didBecomeActiveNotification, object: nil)
        notificationCenter.addObserver(self, selector: #selector(willResignActive), name: Application.willResignActiveNotification, object: nil)
        notificationCenter.addObserver(self, selector: #selector(willTerminate), name: Application.willTerminateNotification, object: nil)
        #if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        notificationCenter.addObserver(self, selector: #selector(didEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        #endif
        let isActive = dependencies.application()?.mainThread_isActive == true
        appStateManager.start(isActive: isActive)
        if isActive { startObserving() }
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
        #if os(macOS) && !SENTRY_NO_UI_FRAMEWORK
        appStateManager.stop(withForce: true)
        #elseif (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        appStateManager.stop()
        #endif
    }

    deinit {
        // Replacing the SDK hub can release this integration without calling uninstall().
        notificationCenter.removeObserver(self, name: nil, object: nil)
        stopObserving()
    }

    @objc private func didBecomeActive() {
        dispatchQueueWrapper.dispatchAsyncOnMainQueueIfNotMainThread { [weak self] in
            self?.startObserving()
        }
    }

    @objc private func willResignActive() {
        dispatchQueueWrapper.dispatchAsyncOnMainQueueIfNotMainThread { [weak self] in
            self?.pauseObserving(backgrounded: false)
        }
    }

    @objc private func didEnterBackground() {
        dispatchQueueWrapper.dispatchAsyncOnMainQueueIfNotMainThread { [weak self] in
            self?.pauseObserving(backgrounded: true)
        }
    }

    @objc private func willTerminate() {
        dispatchQueueWrapper.dispatchAsyncOnMainQueueIfNotMainThread { [weak self] in
            self?.stopObserving()
        }
    }

    private func pauseObserving(backgrounded: Bool) {
        isActive = false
        guard let token = observerToken else { return }
        if !appHangTracker.pauseEpisodeObserver(token: token, backgrounded: backgrounded) {
            stopObserving()
        }
    }

    private func startObserving() {
        guard isInstalled else { return }
        isActive = true
        if let token = observerToken {
            appHangTracker.resumeObserver(token: token)
            return
        }
        observerToken = appHangTracker.addObserver(onDiagnostic: Self.logDiagnostic) { [weak self] token, episode in
            guard episode.outcome == .recovered else { return }
            self?.dispatchQueueWrapper.dispatchAsyncOnMainQueueIfNotMainThread { [weak self] in
                guard let self, !isActive, observerToken == token else { return }
                stopObserving()
            }
        }
    }

    private func stopObserving() {
        guard let token = observerToken else { return }
        observerToken = nil
        appHangTracker.removeObserver(token: token)
    }

    private static func logDiagnostic(for episode: SentryAppHangEpisode, diagnostic: SentryAppHangProfiler.Diagnostic) {
        switch diagnostic {
        case .success(let graph):
            SentrySDKLog.debug("V3 app hang \(episode.outcome) flame graph contains \(graph.nodes.count) nodes across \(graph.trees.count) trees")
        case .failure(let failure):
            SentrySDKLog.warning("Unable to collect a V3 app hang flame graph: \(failure)")
        }
    }
}
