internal import _SentryPrivate

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
import UIKit

protocol AppStartInfoProvider {
    func runtimeInitTimestamp() -> Date
    func isActivePrewarm() -> Bool
}

extension SentryAppStartTrackerHelper: AppStartInfoProvider {}

/// Tracks cold and warm app start time for iOS, tvOS, and Mac Catalyst. The logic for the different
/// app start types is based on https://developer.apple.com/videos/play/wwdc2019/423/. Cold start:
/// After reboot of the device, the app is not in memory and no process exists. Warm start: When the
/// app recently terminated, the app is partially in memory and no process exists.
@_spi(Private) @objc
public final class SentryAppStartTracker: NSObject {

    // MARK: - Instance Properties
    // swiftlint:disable:next missing_docs
    @objc public private(set) var isRunning = false

    let appStateManager: SentryAppStateManager
    private let enablePreWarmedAppStartTracing: Bool
    private let reportingStrategy: StandaloneTransactionStrategy
    let extendedAppLaunchManager: SentryExtendedAppLaunchManager

    private var previousAppState: SentryAppState?
    private var appStartTraceId: SentryId?
    private var wasInBackground = false
    private var didFinishLaunchingTimestamp: Date
    private var dateProvider: SentryCurrentDateProvider
    private var sysctlWrapper: SentrySysctl
    private var appStartInfoProvider: AppStartInfoProvider

    // Passing the tracker as input avoids lazy initialization and a stored self capture.
    private let buildAppStartMeasurementOnce = SentryOnce<(SentryAppStartTracker, Date)> { tracker, appStartEnd in
        tracker.buildAppStartMeasurementWithoutDeduplication(appStartEnd)
    }

    // MARK: - Initialization

    init(
        appStateManager: SentryAppStateManager,
        enablePreWarmedAppStartTracing: Bool,
        dateProvider: SentryCurrentDateProvider,
        sysctlWrapper: SentrySysctl,
        appStartInfoProvider: AppStartInfoProvider,
        extendedAppLaunchManager: SentryExtendedAppLaunchManager
    ) {
        self.appStateManager = appStateManager
        self.enablePreWarmedAppStartTracing = enablePreWarmedAppStartTracing
        self.extendedAppLaunchManager = extendedAppLaunchManager
        self.reportingStrategy = StandaloneTransactionStrategy(extendedAppLaunchManager: extendedAppLaunchManager)
        self.previousAppState = appStateManager.loadPreviousAppState()
        self.dateProvider = dateProvider
        self.didFinishLaunchingTimestamp = dateProvider.date()
        self.sysctlWrapper = sysctlWrapper
        self.appStartInfoProvider = appStartInfoProvider

        super.init()
    }

    deinit {
        stop()
    }

    // MARK: - Public Methods
    func start() {
        // It can happen that the OS posts the didFinishLaunching notification before we register for it
        // or we just don't receive it. In this case the didFinishLaunchingTimestamp would be nil. As
        // the SDK should be initialized in application:didFinishLaunchingWithOptions: or in the init of
        // @main of a SwiftUI we set the timestamp here.
        didFinishLaunchingTimestamp = dateProvider.date()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(didFinishLaunching),
            name: UIApplication.didFinishLaunchingNotification,
            object: nil
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(didEnterBackground),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )

        // Standalone app starts rely on didFinishLaunchingNotification to trigger the
        // measurement. If the SDK is initialized after that notification has already been 
        // posted, the notification is never received and no app start is
        // measured. 
        // There is no reliable way to detect if the notification was already posted.
        // UIApplication.applicationState may be .active in SwiftUI apps during App.init(),
        let traceId = SentryId()
        appStartTraceId = traceId
        SentryAppStartMeasurementProvider.setAppStartTrace(traceId)

        if SentrySDKInternal.appStartMeasurementHybridSDKMode {
            buildAppStartMeasurement(dateProvider.date())
        }

        appStateManager.start()

        isRunning = true
    }

    func stop() {
        // Remove the observers with the most specific detail possible, see
        // https://developer.apple.com/documentation/foundation/nsnotificationcenter/1413994-removeobserver
        NotificationCenter.default.removeObserver(
            self,
            name: UIApplication.didFinishLaunchingNotification,
            object: nil
        )

        NotificationCenter.default.removeObserver(
            self,
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )

        #if DEBUG // Test support.
        isRunning = false
        #endif
    }

    // MARK: - Private Methods
    private func buildAppStartMeasurement(_ appStartEnd: Date) {
        // Tests and debug builds can measure repeated app starts within the same process.
        #if DEBUG // Test support.
        buildAppStartMeasurementWithoutDeduplication(appStartEnd)
        #else
        buildAppStartMeasurementOnce((self, appStartEnd))
        #endif
    }

    // swiftlint:disable function_body_length
    private func buildAppStartMeasurementWithoutDeduplication(_ appStartEnd: Date) {
        self.stop()

        var isPreWarmed = false
        if self.isActivePrewarmAvailable() && self.appStartInfoProvider.isActivePrewarm() {
            SentrySDKLog.info("The app was prewarmed.")

            if self.enablePreWarmedAppStartTracing {
                isPreWarmed = true
            } else {
                SentrySDKLog.info("EnablePreWarmedAppStartTracing disabled. Not measuring app start.")
                return
            }
        }

        let appStartType = self.getStartType()

        if appStartType == .unknown {
            SentrySDKLog.warning("Unknown start type. Not measuring app start.")
            return
        }

        if self.wasInBackground {
            // If the app was already running in the background it's not a cold or warm
            // start.
            SentrySDKLog.info("App was in background. Not measuring app start.")
            return
        }

        // According to a talk at WWDC about optimizing app launch
        // (https://devstreaming-cdn.apple.com/videos/wwdc/2019/423lzf3qsjedrzivc7/423/423_optimizing_app_launch.pdf?dl=1
        // slide 17) no process exists for cold and warm launches. Since iOS 15, though, the system
        // might decide to pre-warm your app before the user tries to open it.
        // Prewarming can stop at any of the app launch steps. Our findings show that most of
        // the prewarmed app starts don't call the main method. Therefore we subtract the
        // time before the module initialization / main method to calculate the app start
        // duration. If prewarming stopped during a later launch step, the reported duration
        // includes the time the process stayed prewarmed, because no maximum duration is
        // applied to app starts. Useful resources:
        // https://developer.apple.com/documentation/uikit/app_and_environment/responding_to_the_launch_of_your_app/about_the_app_launch_sequence#3894431
        // https://developer.apple.com/documentation/metrickit/mxapplaunchmetric,
        // https://twitter.com/steipete/status/1466013492180312068,
        // https://github.com/MobileNativeFoundation/discussions/discussions/146
        // https://eisel.me/startup
        let sysctl = self.sysctlWrapper
        let appStartTimestamp: Date
        let appStartDuration: TimeInterval

        if isPreWarmed {
            appStartDuration = appStartEnd.timeIntervalSince(sysctl.moduleInitializationTimestamp)
            appStartTimestamp = sysctl.moduleInitializationTimestamp
        } else {
            appStartDuration = appStartEnd.timeIntervalSince(sysctl.processStartTimestamp)
            appStartTimestamp = sysctl.processStartTimestamp
        }

        var finalAppStartDuration = appStartDuration
        var finalDidFinishLaunchingTimestamp = self.didFinishLaunchingTimestamp

        // On HybridSDKs, we miss the didFinishLaunchNotification and the
        // didBecomeVisibleNotification. Therefore, we can't set the
        // didFinishLaunchingTimestamp, and we can't calculate the appStartDuration. Instead,
        // the SDK provides the information we know and leaves the rest to the HybridSDKs.
        if SentrySDKInternal.appStartMeasurementHybridSDKMode {
            finalDidFinishLaunchingTimestamp = Date(timeIntervalSinceReferenceDate: 0)
            finalAppStartDuration = 0
        }

        guard let sdkStart = SentrySDKInternal.startTimestamp else {
            SentrySDKLog.debug("Skipping app start measurement: missing SDK start timestamp.")
            return
        }

        let traceId = self.appStartTraceId ?? SentryId()

        let appStartMeasurement = SentryAppStartMeasurement(
            type: appStartType,
            isPreWarmed: isPreWarmed,
            appStartTimestamp: appStartTimestamp,
            runtimeInitSystemTimestamp: sysctl.runtimeInitSystemTimestamp,
            duration: finalAppStartDuration,
            runtimeInitTimestamp: self.appStartInfoProvider.runtimeInitTimestamp(),
            moduleInitializationTimestamp: sysctl.moduleInitializationTimestamp,
            sdkStartTimestamp: sdkStart,
            didFinishLaunchingTimestamp: finalDidFinishLaunchingTimestamp
        )

        // Hybrid SDKs read the measurement through SentrySDK.internal.appStart and report the app start
        // themselves. A native transaction would be a duplicate with a duration of zero.
        if SentrySDKInternal.appStartMeasurementHybridSDKMode {
            // No native transaction will follow, so extendAppStart() must not open one.
            extendedAppLaunchManager.markAppStartCreated()
            SentrySDKInternal.setAppStartMeasurement(appStartMeasurement)
            return
        }

        self.reportingStrategy.report(appStartMeasurement, traceId: traceId)
    }
    // swiftlint:enable function_body_length

    private func getStartType() -> SentryAppStartType {
        // App launched the first time
        guard let previousAppState = previousAppState else {
            return .cold
        }

        let currentAppState = appStateManager.buildCurrentAppState()

        // If the release name is different we assume it's an app upgrade
        if currentAppState.releaseName != previousAppState.releaseName {
            return .cold
        }

        let intervalSincePreviousBootTime = previousAppState.systemBootTimestamp
            .timeIntervalSince(currentAppState.systemBootTimestamp)

        // System rebooted, because the previous boot time is in the past.
        if intervalSincePreviousBootTime < 0 {
            return .cold
        }

        // System didn't reboot, previous and current boot time are the same.
        if intervalSincePreviousBootTime == 0 {
            return .warm
        }

        // This should never be reached as we unsubscribe to didBecomeActive after it is called the
        // first time. If the previous boot time is in the future most likely the system time
        // changed and we can't do anything.
        return .unknown
    }

    private func isActivePrewarmAvailable() -> Bool {
        #if os(iOS)
        // Customer data suggest that app starts are also prewarmed on iOS 14 although this contradicts
        // with Apple docs.
        return true
        #else
        return false
        #endif
    }

    @objc
    private func didFinishLaunching() {
        didFinishLaunchingTimestamp = dateProvider.date()
        buildAppStartMeasurement(didFinishLaunchingTimestamp)
    }

    @objc
    private func didEnterBackground() {
        wasInBackground = true
        SentryAppStartMeasurementProvider.setAppStartTrace(nil)
    }
}

#endif // (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
