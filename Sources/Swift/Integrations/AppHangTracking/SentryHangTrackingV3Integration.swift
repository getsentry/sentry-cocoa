internal import _SentryPrivate
import Foundation
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
import UIKit
#endif

typealias SentryHangTrackingV3IntegrationDependencies = AppHangTrackerProvider & ApplicationProvider & ExtensionDetectorProvider & NotificationCenterProvider & DispatchQueueWrapperProvider & AppHangProfilerBuilder & AppStateManagerProvider

/// Observes main run-loop delays while the app is active, or for the SDK lifetime on headless macOS.
/// The SDK installs and uninstalls this integration on the main thread.
final class SentryHangTrackingV3Integration<Dependencies: SentryHangTrackingV3IntegrationDependencies>: NSObject, SwiftIntegration {
    static var name: String { "SentryHangTrackingV3Integration" }

    private let appHangTracker: SentryAppHangTracker
    private let appStateManager: SentryAppStateManager
    private let notificationCenter: SentryNSNotificationCenterWrapper
    private let dispatchQueueWrapper: SentryDispatchQueueWrapper
    private let profilingThreshold: SentryDuration
    private let reportingThreshold: SentryDuration
    private let profilerBuilder: AppHangProfilerBuilder
    private let sampleInterval: TimeInterval
    private let maxDuration: TimeInterval
    private var subscription: (token: SentryAppHangTrackerObserverToken, profiler: SentryAppHangProfiler)?
    private var isActive = false
    private var isInstalled = true

    init?(with options: Options, dependencies: Dependencies) {
        guard options.experimental.hangs.enableV3 else { return nil }
        if let identifier = dependencies.extensionDetector.getExtensionPointIdentifier(), identifier.isDisabledExtensionPointIdentifier {
            SentrySDKLog.debug("Not enabling V3 app hang tracking for extension: \(identifier)")
            return nil
        }

        appHangTracker = dependencies.appHangTracker
        appStateManager = dependencies.appStateManager
        notificationCenter = dependencies.notificationCenterWrapper
        dispatchQueueWrapper = dependencies.dispatchQueueWrapper
        profilingThreshold = options.experimental.hangs.profilingThreshold
        reportingThreshold = options.experimental.hangs.reportingThreshold
        sampleInterval = options.experimental.hangs.profilingSampleInterval.timeInterval
        maxDuration = options.experimental.hangs.profilingMaxDuration.timeInterval
        profilerBuilder = dependencies
        super.init()

        #if (os(iOS) || os(tvOS) || os(visionOS) || os(macOS)) && !SENTRY_NO_UI_FRAMEWORK
        notificationCenter.addObserver(self, selector: #selector(didBecomeActive), name: Application.didBecomeActiveNotification, object: nil)
        notificationCenter.addObserver(self, selector: #selector(willResignActive), name: Application.willResignActiveNotification, object: nil)
        notificationCenter.addObserver(self, selector: #selector(willTerminate), name: Application.willTerminateNotification, object: nil)
        #if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        notificationCenter.addObserver(self, selector: #selector(didEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        #endif
        let isActive = dependencies.application()?.mainThread_isActive == true
        appStateManager.start(isActive: isActive)
        profilerBuilder.capturePendingAppHangs()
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
        if let (token, profiler) = subscription {
            profiler.stop()
            dispatchQueueWrapper.dispatchAsyncOnMainQueueIfNotMainThread { [appHangTracker] in
                appHangTracker.removeObserver(token: token)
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
        guard let (token, _) = subscription else { return }
        if !appHangTracker.pauseEpisodeObserver(token: token, backgrounded: backgrounded) {
            stopObserving()
        }
    }

    private func startObserving() {
        guard isInstalled else { return }
        isActive = true
        if let (token, _) = subscription {
            appHangTracker.resumeEpisodeObserver(token: token)
            return
        }
        let profiler = profilerBuilder.getAppHangProfiler(interval: sampleInterval, maxDuration: maxDuration) { episode, diagnostic in
            Self.logDiagnostic(diagnostic, for: episode)
        }
        let token = appHangTracker.addObserver(
            profilingThreshold: profilingThreshold,
            reportingThreshold: reportingThreshold,
            tracksProgress: true
        ) { [weak self] episode in
            SentrySDKLog.debug("V3 app hang \(episode.outcome): \(episode.duration.timeInterval)s, sampling eligible: \(episode.isSamplingEligible), reporting eligible: \(episode.isReportingEligible)")
            profiler.observe(episode)
            if episode.outcome == .recovered {
                self?.dispatchQueueWrapper.dispatchAsyncOnMainQueueIfNotMainThread { [weak self] in
                    guard let self, !isActive, subscription?.profiler === profiler else { return }
                    stopObserving()
                }
            }
        }
        subscription = (token, profiler)
    }

    private func stopObserving() {
        guard let (token, profiler) = subscription else { return }
        subscription = nil
        profiler.stop()
        appHangTracker.removeObserver(token: token)
    }

    private static func logDiagnostic(_ diagnostic: SentryAppHangProfiler.Diagnostic, for episode: SentryAppHangEpisode) {
        switch diagnostic {
        case .success(let graph):
            SentrySDKLog.debug("V3 app hang \(episode.outcome) flame graph contains \(graph.nodes.count) nodes across \(graph.trees.count) trees")
        case .failure(let failure):
            SentrySDKLog.warning("Unable to collect a V3 app hang flame graph: \(failure)")
        }
    }
}
