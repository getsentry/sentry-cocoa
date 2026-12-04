//swiftlint:disable file_length missing_docs

internal import _SentryPrivate
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
import UIKit
#endif

// Declare the application provider block at the top level to prevent capturing 'self'
// from the dependency container, which would create cyclic dependencies and memory leaks.
let defaultApplicationProvider: () -> SentryApplication? = {
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
    return UIApplication.shared
#elseif os(macOS) && !SENTRY_NO_UI_FRAMEWORK
    return NSApplication.shared
#else
    return nil
#endif
}

// MARK: - Extensions
extension SentryFileManager: SentryFileManagerProtocol { }

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
@_spi(Private) extension SentryDelayedFramesTracker: SentryDelayedFramesTrackerWrapper {
    func getFramesDelay(_ startSystemTimestamp: UInt64, endSystemTimestamp: UInt64, isRunning: Bool, slowFrameThreshold: CFTimeInterval) -> SentryFramesDelayResult {
        let objcResult = getFramesDelayObjC(startSystemTimestamp, endSystemTimestamp: endSystemTimestamp, isRunning: isRunning, slowFrameThreshold: slowFrameThreshold)
        // The Objective-C tracker reports a negative duration when it can't calculate the delay.
        guard objcResult.delayDuration >= 0 else {
            return .unavailable
        }
        return .delay(duration: objcResult.delayDuration, framesContributingToDelayCount: objcResult.framesContributingToDelayCount)
    }
}
#endif

// MARK: - SentryDependencyContainer
// swiftlint:disable type_body_length
@_spi(Private) @objc public final class SentryDependencyContainer: NSObject {

    // MARK: Private

    private static let instanceLock = NSRecursiveLock()
    private static var instance: SentryDependencyContainer = {
        let container = SentryDependencyContainer()
#if os(iOS) || os(macOS)
        container.profilingSDKBackend.activate()
#endif
        return container
    }()

#if os(iOS) || os(macOS)
    private let profilingSDKBackend = SentryDefaultProfilerSDKBackend()
#endif
    private let paramLock = NSRecursiveLock()

    private func getLazyVar<T>(_ keyPath: ReferenceWritableKeyPath<SentryDependencyContainer, T?>, builder: () -> T) -> T {
        paramLock.synchronized {
            guard let result = self[keyPath: keyPath] else {
                let result = builder()
                self[keyPath: keyPath] = result
                return result
            }
            return result
        }
    }

    private func getOptionalLazyVar<T>(_ keyPath: ReferenceWritableKeyPath<SentryDependencyContainer, T?>, builder: () -> T?) -> T? {
        paramLock.synchronized {
            guard let result = self[keyPath: keyPath] else {
                let result = builder()
                self[keyPath: keyPath] = result
                return result
            }
            return result
        }
    }

    // MARK: Public

    private var _startOptions: Options?
    @objc public var startOptions: Options? {
        get { paramLock.synchronized { _startOptions } }
        set { paramLock.synchronized { _startOptions = newValue } }
    }

    @objc public static func sharedInstance() -> SentryDependencyContainer {
        instanceLock.synchronized {
            return instance
        }
    }

    /**
     * Resets all dependencies.
     */
    @objc public static func reset() {
        instanceLock.synchronized {
            // Access _startOptions directly instead of through the paramLock-protected getter
            // to avoid a deadlock: instanceLock → paramLock here vs paramLock → instanceLock
            // in lazy var builders that transitively call sharedInstance(). This is safe because
            // instanceLock blocks the only external write path (SentrySDK.setStart → sharedInstance).
            let currentOptions = instance._startOptions
            instance.reachability.removeAllObservers()
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
            instance._framesTracker?.stop()
#endif
            let newInstance = SentryDependencyContainer()
            newInstance._startOptions = currentOptions
#if os(iOS) || os(macOS)
            newInstance.profilingSDKBackend.activate()
#endif
            instance = newInstance
        }
    }

#if DEBUG // Test support.
    var applicationOverride: SentryApplication?
#if os(iOS) && !SENTRY_NO_UI_FRAMEWORK && !SDK_V10
    var windowFactoryOverride: SentryUserFeedbackWindowFactory?
#endif
#endif
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
    var sessionReplayCaptureScheduler: SentrySessionReplayRunLoopCaptureScheduler = DefaultSentrySessionReplayRunLoopCaptureScheduler()
#endif
    @objc public func application() -> SentryApplication? {
#if DEBUG // Test support.
    let `override` = self.applicationOverride
    if let `override` {
        return `override`
    }
#endif
        return defaultApplicationProvider()
    }

    private lazy var sessionDispatchQueue = SentryDispatchQueueWrapper(name: "io.sentry.session-tracker")

    func getSessionTracker(with options: Options) -> SessionTracker {
        return SessionTracker(options: options, applicationProvider: defaultApplicationProvider, dateProvider: dateProvider, notificationCenter: notificationCenterWrapper, dispatchQueue: sessionDispatchQueue)
    }

    @objc public var currentScopeStorage = SentryCurrentScopeStorage()

    @objc public var dispatchQueueWrapper = Dependencies.dispatchQueueWrapper
    @objc public var random = Dependencies.random
    @objc public var threadWrapper = Dependencies.threadWrapper
    @objc public var binaryImageCache = Dependencies.binaryImageCache
    @objc public var dateProvider: SentryCurrentDateProvider = Dependencies.dateProvider
    public var currentRun = Dependencies.currentRun
    @objc public var notificationCenterWrapper = Dependencies.notificationCenterWrapper
    @objc public var processInfoWrapper = Dependencies.processInfoWrapper
    private static var isSimulatorBuild: Bool {
#if targetEnvironment(simulator)
        true
#else
        false
#endif
    }
#if !SDK_V10
    private var _crashWrapperOverride: SentryCrashReporter?
    @objc public var crashWrapper: SentryCrashReporter {
        get {
            paramLock.synchronized {
                _crashWrapperOverride ?? SentryCrashV9Backend.crashWrapper(for: self)
            }
        }
        set {
            paramLock.synchronized {
                _crashWrapperOverride = newValue
            }
        }
    }

    @objc public func captureUnhandledException(_ exception: NSException) {
        SentryCrashV9Backend.capture(exception: exception, dependencies: self)
    }
#endif // !SDK_V10
#if DEBUG // Test support.
    var activeCrashReporterStateOverride: SentryCrashReporterState?
#endif
    @objc public var activeCrashReporterState: SentryCrashReporterState {
#if DEBUG // Test support.
        if let activeCrashReporterStateOverride {
            return activeCrashReporterStateOverride
        }
#endif
#if SDK_V10
        return kscrashQuery
#else
        return crashWrapper
#endif
    }
    @objc public var dispatchFactory = SentryDispatchFactory()
    @objc public var timerFactory = SentryNSTimerFactory()
    private var _fileIOTracker: SentryFileIOTracker?
    @objc public lazy var fileIOTracker: SentryFileIOTracker = getLazyVar(\._fileIOTracker) {
        SentryFileIOTracker(threadInspector: self.threadInspector, processInfoWrapper: Dependencies.processInfoWrapper)
    }
    private var _threadInspector: SentryThreadInspector?
    @objc public lazy var threadInspector: SentryThreadInspector = getLazyVar(\._threadInspector) {
        SentryThreadInspector(options: self.startOptions)
    }
    /// Created with the container and not from the start options, because the SDK starts it with
    /// the options of every start, and the coordinator can be created before the first one.
    let eventSourceOrchestrator = SentryEventSourceOrchestrator()
    private var _eventSourceCoordinator: SentryEventSourceCoordinator?
    /// `nil` without a file manager, which the SDK doesn't have when it can't create its
    /// directories. The coordinator keeps what it knows about runs in files, so without them
    /// ``eventSourceSink`` hands the reports to the hub directly.
    lazy var eventSourceCoordinator: SentryEventSourceCoordinator? = getOptionalLazyVar(\._eventSourceCoordinator) {
        guard let fileManager = fileManager else {
            SentrySDKLog.warning("Without a file manager, reports of event sources aren't matched to the reports of other sources.")
            return nil
        }
        return SentryEventSourceCoordinator(
            downstream: SentryHubEventSourceSink(dependencies: SentrySDKCurrentHubProvider()),
            orchestrator: eventSourceOrchestrator,
            fatalRunRecordStore: SentryFatalRunRecordStore(fileManager: fileManager, dateProvider: dateProvider),
            heldFatalReportStore: SentryHeldFatalReportStore(fileManager: fileManager),
            dateProvider: dateProvider,
            dispatchQueueWrapper: dispatchQueueWrapper,
            notificationCenter: notificationCenterWrapper
        )
    }
    private var _eventSourceSink: SentryEventSourceSink?
    /// The sink every event source submits to. Decided once, so all sources share it.
    lazy var eventSourceSink: SentryEventSourceSink = getLazyVar(\._eventSourceSink) { () -> SentryEventSourceSink in
        if let eventSourceCoordinator = eventSourceCoordinator {
            return eventSourceCoordinator
        }
        return SentryHubEventSourceSink(dependencies: SentrySDKCurrentHubProvider())
    }
    private var _crashHandlerEventSource: SentryCrashHandlerEventSource?
    @objc public lazy var crashHandlerEventSource: SentryCrashHandlerEventSource = getLazyVar(\._crashHandlerEventSource) {
        SentryCrashHandlerEventSource(sink: eventSourceSink)
    }
    var nsDataSwizzling = SentryNSDataSwizzling()
    var nsFileManagerSwizzling = SentryNSFileManagerSwizzling()
    @objc public var rateLimits: RateLimits = DefaultRateLimits(
        retryAfterHeaderParser: RetryAfterHeaderParser(httpDateParser: HttpDateParser(), currentDateProvider: Dependencies.dateProvider),
        andRateLimitParser: RateLimitParser(currentDateProvider: Dependencies.dateProvider),
        currentDateProvider: Dependencies.dateProvider)
    @objc public var reachability = SentryReachability()
    @objc public var sysctlWrapper = Dependencies.sysctlWrapper
    var debuggerStatusProvider: SentryDebuggerStatusProvider { sysctlWrapper }
    private var _applicationStateProvider: SentryApplicationStateProvider?
    @objc public var applicationStateProvider: SentryApplicationStateProvider {
        get {
            getLazyVar(\._applicationStateProvider) {
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
                self.threadsafeApplication
#else
                SentryAlwaysForegroundApplicationStateProvider()
#endif
            }
        }
        set { paramLock.synchronized { _applicationStateProvider = newValue } }
    }
    @objc public var debugImageProvider = Dependencies.debugImageProvider
    @objc public var objcRuntimeWrapper: SentryObjCRuntimeWrapper = SentryDefaultObjCRuntimeWrapper()
    var extensionDetector: SentryExtensionDetector = {
        SentryExtensionDetector(infoPlistWrapper: Dependencies.infoPlistWrapper)
    }()
    lazy var networkTracker: SentryNetworkTrackerProtocol = {
        SentryDefaultNetworkTracker(options: self.startOptions, dependencies: self)
    }()

    // This is a var so that it's initialized lazily on first access. It never should get set
    // to a different value.
    lazy var runLoopDelayTracker: SentryRunLoopDelayTracker = {
        SentryDefaultRunLoopDelayTracker(dependencies: self)
    }()
    lazy var appHangTracker: SentryAppHangTracker = {
        SentryDefaultAppHangTracker(runLoopDelayTracker: self.runLoopDelayTracker)
    }()

    private var _appHangProfilingQueue: SentryDispatchQueueWrapper?
    private var _appHangStore: SentryAppHangStore?

    private func getAppHangStore(_ options: Options) -> SentryAppHangStore? {
        #if !SDK_V10
        guard options.experimental.hangs.enableV3 else { return nil }
        #endif
        return getOptionalLazyVar(\._appHangStore) {
            fileManager.map { SentryAppHangStore(fileManager: $0, runId: currentRun.id) }
        }
    }

    private var appHangProfilingQueue: SentryDispatchQueueWrapper {
        getLazyVar(\._appHangProfilingQueue) {
            dispatchFactory.createUtilityQueue("io.sentry.app-hang-profiling", relativePriority: 0)
        }
    }

    func capturePendingAppHangs() {
        let currentAppState: SentryAppState?
        #if (os(iOS) || os(tvOS) || os(visionOS) || os(macOS)) && !SENTRY_NO_UI_FRAMEWORK
        currentAppState = SentrySDKInternal.startInvocations == 1 && !SentrySDKInternal.crashReporterInstalled
            ? appStateManager.buildCurrentAppState() : nil
        #else
        currentAppState = nil
        #endif
        capturePendingAppHangs(withoutCrashReporter: currentAppState)
    }

    private func capturePendingAppHangs(withoutCrashReporter currentAppState: SentryAppState?) {
        guard let options = startOptions, let store = getAppHangStore(options) else { return }
        let reporter = SentryAppHangReporter(sink: eventSourceSink, beforeSend: options.experimental.hangs.beforeSendHang)
        let hub = SentrySDKInternal.currentHub()
        appHangProfilingQueue.dispatchAsync { [weak hub] in
            guard let hub, hub === SentrySDKInternal.currentHub() else { return }
            if let currentAppState {
                store.classifyPreviousRun(currentAppState: currentAppState, crashedLastLaunch: nil)
            }
            reporter.capturePending(from: store) {
                hub === SentrySDKInternal.currentHub()
            }
        }
    }

    func getAppHangProfiler(interval: TimeInterval, maxDuration: TimeInterval, onFinished: @escaping SentryAppHangProfiler.Completion) -> SentryAppHangProfiler {
        let persistence = startOptions.flatMap { options in
            getAppHangStore(options).map { store in
                let scope = SentrySDKInternal.currentHub().scope
                let release = options.releaseName
                let environment = options.environment
                let dist = options.dist ?? Bundle.main.infoDictionary?["CFBundleVersion"] as? String
                let crashHandlerEnabled = SentrySDKInternal.crashReporterInstalled
                return SentryAppHangProfiler.Persistence(store: store) {
                    .init(release: release, environment: environment, dist: dist,
                          scope: SentrySerializationSwift.data(withJSONObject: scope.serialize()), crashHandlerEnabled: crashHandlerEnabled)
                }
            }
        }
        let hub = SentrySDKInternal.currentHub()
        return SentryAppHangProfiler(interval: interval, maxDuration: maxDuration, dependencies: self, queue: appHangProfilingQueue, persistence: persistence) { [weak self, weak hub] episode, diagnostic in
            onFinished(episode, diagnostic)
            if episode.outcome == .recovered, hub != nil, hub === SentrySDKInternal.currentHub() {
                self?.capturePendingAppHangs(withoutCrashReporter: nil)
            }
        }
    }

    private var _memoryMetricsProvider: SentryMemoryMetricsProvider?
    var memoryMetricsProvider: SentryMemoryMetricsProvider {
        get {
            getLazyVar(\._memoryMetricsProvider) {
                SentryDefaultMemoryMetricsProvider()
            }
        }
        set { paramLock.synchronized { _memoryMetricsProvider = newValue } }
    }

    private var _systemInfoProvider: SentrySystemInfoProvider?
    var systemInfoProvider: SentrySystemInfoProvider {
        getLazyVar(\._systemInfoProvider) {
#if !os(watchOS) && !os(macOS) && !SENTRY_NO_UI_FRAMEWORK
            let vendorIdentifierProvider: (() -> UUID?)? = {
                Dependencies.uiDeviceWrapper.currentDevice.identifierForVendor
            }
#else
            let vendorIdentifierProvider: (() -> UUID?)? = nil
#endif
            return SentryDefaultSystemInfoProvider(
                memoryMetricsProvider: self.memoryMetricsProvider,
                binaryImageCache: Dependencies.binaryImageCache,
                dateProvider: self.dateProvider,
                vendorIdentifierProvider: vendorIdentifierProvider
            )
        }
    }

    private var _scopeContextEnricher: SentryScopeContextEnricher?
    @objc public var scopeContextEnricher: SentryScopeContextEnricher {
        getLazyVar(\._scopeContextEnricher) {
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK && !targetEnvironment(macCatalyst)
            let osVersionProvider = { Dependencies.uiDeviceWrapper.getSystemVersion() }
#else
            let osVersionProvider = {
                let version = ProcessInfo.processInfo.operatingSystemVersion
                return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
            }
#endif
#if (os(iOS) || os(tvOS)) && !SENTRY_NO_UI_FRAMEWORK
            let screenSizeProvider = { SentryDependencyContainerSwiftHelper.activeScreenSize() }
#else
            let screenSizeProvider = { CGSize.zero }
#endif
            return SentryDefaultScopeContextEnricher(
                processInfoWrapper: Dependencies.processInfoWrapper,
                systemInfoProvider: self.systemInfoProvider,
                osVersionProvider: osVersionProvider,
                screenSizeProvider: screenSizeProvider
            )
        }
    }

#if os(iOS) && !SENTRY_NO_UI_FRAMEWORK
#if !targetEnvironment(macCatalyst)
    private var _hingeObserver: SentryHingeObserver?
    /// Shared between the hinge breadcrumbs, which start it, and the extra device context, which
    /// reads its current state.
    var hingeObserver: SentryHingeObserver {
        getLazyVar(\._hingeObserver) {
            SentryHingeObserver(
                applicationProvider: { [weak self] in self?.application() },
                notificationCenterWrapper: self.notificationCenterWrapper,
                dispatchQueueWrapper: self.dispatchQueueWrapper
            )
        }
    }

    private var _extraContextProvider: SentryExtraContextProvider?
    @objc public lazy var extraContextProvider: SentryExtraContextProvider = getLazyVar(\._extraContextProvider) {
        SentryExtraContextProvider(memoryMetricsProvider: self.memoryMetricsProvider, processInfoWrapper: Dependencies.processInfoWrapper, deviceWrapper: Dependencies.uiDeviceWrapper, hingeObserver: self.hingeObserver, reachability: self.reachability)
    }
#else
    private var _extraContextProvider: SentryExtraContextProvider?
    @objc public lazy var extraContextProvider: SentryExtraContextProvider = getLazyVar(\._extraContextProvider) {
        SentryExtraContextProvider(memoryMetricsProvider: self.memoryMetricsProvider, processInfoWrapper: Dependencies.processInfoWrapper, deviceWrapper: Dependencies.uiDeviceWrapper, reachability: self.reachability)
    }
#endif // !targetEnvironment(macCatalyst)
#else
    private var _extraContextProvider: SentryExtraContextProvider?
    @objc public lazy var extraContextProvider: SentryExtraContextProvider = getLazyVar(\._extraContextProvider) {
        SentryExtraContextProvider(memoryMetricsProvider: self.memoryMetricsProvider, processInfoWrapper: Dependencies.processInfoWrapper, reachability: self.reachability)
    }
#endif

    private var _eventContextEnricher: SentryEventContextEnricher?
    @objc public var eventContextEnricher: SentryEventContextEnricher {
        getLazyVar(\._eventContextEnricher) {
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
            SentryDefaultEventContextEnricher(applicationStateProvider: { [weak self] in
                self?.threadsafeApplication.applicationState
            })
#else
            SentryDefaultEventContextEnricher()
#endif
        }
    }

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
    @objc public var uiDeviceWrapper: SentryUIDeviceWrapper = Dependencies.uiDeviceWrapper
    @objc public var threadsafeApplication = SentryThreadsafeApplication(applicationProvider: defaultApplicationProvider, notificationCenter: Dependencies.notificationCenterWrapper, dispatchQueueWrapper: Dependencies.dispatchQueueWrapper)
    @objc public var swizzleWrapper = SentrySwizzleWrapper()

    // MARK: Lazy Vars

    private var _watchdogTerminationAttributesProcessor: SentryWatchdogTerminationAttributesProcessor?
    @objc public lazy var watchdogTerminationAttributesProcessor =
        getLazyVar(\._watchdogTerminationAttributesProcessor) {
            SentryWatchdogTerminationAttributesProcessor(
                withDispatchQueueWrapper: dispatchFactory.createUtilityQueue("io.sentry.watchdog-termination-tracking.fields-processor", relativePriority: 0),
                scopePersistentStore: scopePersistentStore)
        }

    private var _uiViewControllerPerformanceTracker: SentryUIViewControllerPerformanceTracker?
    @objc public lazy var uiViewControllerPerformanceTracker = getLazyVar(\._uiViewControllerPerformanceTracker) {
        SentryUIViewControllerPerformanceTracker()
    }

    private var _framesTracker: SentryFramesTracker?
    @objc public lazy var framesTracker = getLazyVar(\._framesTracker) {
        let sentryAutoTransactionMaxDuration = 500.0
        let delayedFramesTracker = SentryDelayedFramesTracker(keepDelayedFramesDuration: sentryAutoTransactionMaxDuration)
        return SentryFramesTracker(frameSource: makeFrameSource(), dateProvider: dateProvider, dispatchQueueWrapper: dispatchQueueWrapper, notificationCenter: notificationCenterWrapper, delayedFramesTracker: delayedFramesTracker)
    }

    func makeFrameSource() -> SentryFrameSource {
        makeFrameSource(options: startOptions)
    }

    func makeFrameSource(options: Options?) -> SentryFrameSource {
        // UIUpdateLink lets the tracker observe frames without waking up the app for every frame.
        // It isn't available on Mac Catalyst.
        #if !targetEnvironment(macCatalyst)
        if #available(iOS 18.0, tvOS 18.0, visionOS 2.0, *), options?.experimental.enableUIUpdateLinkFramesTracking == true {
            let uiUpdateObserver = SentryUIUpdateLinkObserver(notificationCenter: notificationCenterWrapper, dispatchQueueWrapper: dispatchQueueWrapper, applicationProvider: defaultApplicationProvider)
            return SentryUpdateLinkFrameSource(dateProvider: dateProvider, runLoopObserver: SentryMainRunLoopActivityObserver(), uiUpdateObserver: uiUpdateObserver)
        }
        #endif
        return SentryDisplayLinkFrameSource(displayLinkWrapper: SentryDisplayLinkWrapper(), dateProvider: dateProvider)
    }

    private var _viewHierarchyProvider: SentryViewHierarchyProvider?
    @objc public lazy var viewHierarchyProvider: SentryViewHierarchyProvider? = getOptionalLazyVar(\._viewHierarchyProvider) {
        SentryViewHierarchyProvider(dispatchQueueWrapper: dispatchQueueWrapper, applicationProvider: defaultApplicationProvider)
    }

    private var _watchdogTerminationBreadcrumbProcessor: SentryWatchdogTerminationBreadcrumbProcessor?
    func getWatchdogTerminationBreadcrumbProcessor(_ options: Options) -> SentryWatchdogTerminationBreadcrumbProcessor? {
        getOptionalLazyVar(\._watchdogTerminationBreadcrumbProcessor) {
            guard let fileManager = fileManager else {
                SentrySDKLog.fatal("File manager is not available")
                return nil
            }

            return SentryDefaultWatchdogTerminationBreadcrumbProcessor(
                maxBreadcrumbs: Int(options.maxBreadcrumbs),
                fileManager: fileManager,
                dispatchQueueWrapper: dispatchFactory.createUtilityQueue(
                    "io.sentry.watchdog-termination-tracking.breadcrumbs-processor",
                    relativePriority: 0
                )
            )
        }
    }

    private var terminationTracker: SentryWatchdogTerminationTracker?
    func getWatchdogTerminationTracker(_ options: Options) -> SentryWatchdogTerminationTracker? {
        getOptionalLazyVar(\.terminationTracker) {

            guard let fileManager = fileManager else {
                SentrySDKLog.fatal("File manager is not available")
                return nil
            }

            guard let scopeStore = scopePersistentStore else {
                SentrySDKLog.fatal("Scope persistent store is not available")
                return nil
            }

            let dispatchQueueWrapper = dispatchFactory.createUtilityQueue("io.sentry.watchdog-termination-tracker", relativePriority: 0)

            let logic = SentryWatchdogTerminationLogic(
                options: options,
                activeCrashReporterState: activeCrashReporterState,
                isSimulatorBuild: Self.isSimulatorBuild,
                appStateManager: appStateManager,
                appHangStore: getAppHangStore(options)
            )
            return SentryWatchdogTerminationTracker(
                options: options,
                watchdogTerminationLogic: logic,
                appStateManager: appStateManager,
                dispatchQueueWrapper: dispatchQueueWrapper,
                fileManager: fileManager,
                scopePersistentStore: scopeStore,
                eventSourceSink: eventSourceSink)
        }
    }

    func getUIViewControllerSwizzlingBuilder(_ options: Options) -> SentryUIViewControllerSwizzling {

        let dispatchQueue = dispatchFactory.createHighPriorityQueue("io.sentry.ui-view-controller-swizzling")

        let subClassFinder = SentrySubClassFinder(
            dispatchQueue: dispatchQueue,
            objcRuntimeWrapper: objcRuntimeWrapper,
            swizzleClassNameExcludes: options.swizzleClassNameExcludes
        )

        let swizzling = SentryUIViewControllerSwizzling(
            options: options,
            dispatchQueue: dispatchQueue,
            objcRuntimeWrapper: objcRuntimeWrapper,
            subClassFinder: subClassFinder,
            processInfoWrapper: processInfoWrapper,
            performanceTracker: uiViewControllerPerformanceTracker
        )

        return swizzling
    }

    func getUIEventTracker(_ options: Options) -> SentryUIEventTracker {
        let eventProcessor = SentryUIEventTrackerTransactionEventProcessor(idleTimeout: options.idleTimeout)
        return SentryUIEventTracker(
            options: .init(reportAccessibilityIdentifier: options.reportAccessibilityIdentifier),
            eventProcessor: eventProcessor,
            swizzleWrapper: swizzleWrapper
        )
    }

    func getAppStartTracker(_ options: Options) -> SentryAppStartTracker {
        #if SDK_V10
        return SentryAppStartTracker(
            appStateManager: appStateManager,
            enablePreWarmedAppStartTracing: options.enablePreWarmedAppStartTracing,
            dateProvider: dateProvider,
            sysctlWrapper: sysctlWrapper,
            appStartInfoProvider: appStartInfoProvider,
            extendedAppLaunchManager: extendedAppLaunchManager
        )
        #else
        return SentryAppStartTracker(
            appStateManager: appStateManager,
            framesTracker: framesTracker,
            enablePreWarmedAppStartTracing: options.enablePreWarmedAppStartTracing,
            enableStandaloneAppStartTracing: options.enableStandaloneAppStartTracing,
            dateProvider: dateProvider,
            sysctlWrapper: sysctlWrapper,
            appStartInfoProvider: appStartInfoProvider,
            extendedAppLaunchManager: extendedAppLaunchManager
        )
        #endif
    }

    private var _appStartInfoProvider: AppStartInfoProvider?
    lazy var appStartInfoProvider: AppStartInfoProvider = getLazyVar(\._appStartInfoProvider) {
        SentryAppStartTrackerHelper()
    }

    private var _extendedAppLaunchManager: SentryExtendedAppLaunchManager?
    var extendedAppLaunchManager: SentryExtendedAppLaunchManager {
        get { getLazyVar(\._extendedAppLaunchManager) { SentryExtendedAppLaunchManager() } }
        set { _extendedAppLaunchManager = newValue }
    }
#endif

    func getPreviousRunSessionFinalizer(
        options: Options,
        crashedLastLaunch: Bool,
        activeDurationSinceLastCrash: TimeInterval
    ) -> PreviousRunSessionFinalizer? {
        guard let fileManager = fileManager else {
            SentrySDKLog.fatal("File manager is not available")
            return nil
        }

        let hangEvidence: PreviousRunSessionFinalizer.HangEvidence
        #if (os(iOS) || os(tvOS) || os(visionOS) || os(macOS)) && !SENTRY_NO_UI_FRAMEWORK
        let appHangStore = getAppHangStore(options)
        if let appHangStore {
            // Classify before the new run writes evidence, even if no session needs finalizing.
            let fatal = SentrySDKInternal.startInvocations == 1
                ? appHangStore.classifyPreviousRun(currentAppState: appStateManager.buildCurrentAppState(), crashedLastLaunch: crashedLastLaunch)
                : nil
            hangEvidence = .v3(fatal: fatal.map { record in
                (timestamp: record.updatedAt, storeSession: { appHangStore.writeSession($0, for: record) })
            })
        } else {
            hangEvidence = .legacy
        }
        #else
        hangEvidence = .legacy
        #endif

        let isWatchdogTermination: (() -> Bool)?
        #if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        isWatchdogTermination = SentryWatchdogTerminationLogic(
            options: options,
            activeCrashReporterState: activeCrashReporterState,
            isSimulatorBuild: Self.isSimulatorBuild,
            appStateManager: appStateManager,
            appHangStore: appHangStore
        ).isWatchdogTermination
        #else
        isWatchdogTermination = nil
        #endif
        return PreviousRunSessionFinalizer(
            crashedLastLaunch: crashedLastLaunch,
            activeDurationSinceLastCrash: activeDurationSinceLastCrash,
            isWatchdogTermination: isWatchdogTermination,
            hangEvidence: hangEvidence,
            fileManager: fileManager,
            dateProvider: dateProvider
        )
    }

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
    private var _screenshotSource: SentryScreenshotSource?
    // Computed property (not a `lazy var`): a `lazy var` caches its first value
    // forever. If `screenshotSource` is first accessed before `startOptions` is
    // set — e.g. a hybrid SDK touching `SentrySDK.internal` before `SentrySDK.start` —
    // the builder returns `nil` and a `lazy var` would cache that `nil` permanently,
    // so screenshots could never be captured for the rest of the process. As a
    // computed property, `getOptionalLazyVar` re-runs the builder until `startOptions`
    // is available and only then caches the built source in `_screenshotSource`.
    @objc public var screenshotSource: SentryScreenshotSource? {
        get {
            getOptionalLazyVar(\._screenshotSource) {
                guard let options = self.startOptions else {
                    return nil
                }

                let viewRenderer: SentryViewRenderer
                if options.screenshot.enableViewRendererV2 {
                    viewRenderer = SentryViewRendererV2(enableFastViewRendering: options.screenshot.enableFastViewRendering)
                } else {
                    viewRenderer = SentryDefaultViewRenderer()
                }

                #if SDK_V10
                let redactOptions = options.privacy
                #else
                let redactOptions = options.screenshot
                #endif // SDK_V10
                let photographer = SentryViewPhotographer(
                    renderer: viewRenderer,
                    redactOptions: redactOptions,
                    enableMaskRendererV2: options.screenshot.enableViewRendererV2,
                    dateProvider: self.dateProvider)
                return SentryScreenshotSource(photographer: photographer)
            }
        }
        // Keep a setter (a `lazy var` was settable) so tests can inject a mock source.
        set {
            paramLock.synchronized { _screenshotSource = newValue }
        }
    }
#endif

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
    private var _sessionReplayBreadcrumbConverter: SentryReplayBreadcrumbConverter?
    var sessionReplayBreadcrumbConverter: SentryReplayBreadcrumbConverter {
        get { getLazyVar(\._sessionReplayBreadcrumbConverter) { SentrySRDefaultBreadcrumbConverter() } }
        set { _sessionReplayBreadcrumbConverter = newValue }
    }
#endif

    private var _fileManager: SentryFileManager?
    @objc public lazy var fileManager: SentryFileManager? = getOptionalLazyVar(\._fileManager) {
        do {
            return try SentryFileManager(dateProvider: Dependencies.dateProvider, dispatchQueueWrapper: Dependencies.dispatchQueueWrapper)
        } catch {
            SentrySDKLog.debug("Could not create file manager - \(error)")
            return nil
        }
    }
    private var _scopePersistentStore: SentryScopePersistentStore?
    @objc public lazy var scopePersistentStore = getOptionalLazyVar(\._scopePersistentStore) {
        SentryScopePersistentStore(fileManager: fileManager, dispatchQueueWrapper: dispatchQueueWrapper)
    }
    private var _globalEventProcessor: SentryGlobalEventProcessor?
    @objc public lazy var globalEventProcessor = getLazyVar(\._globalEventProcessor) {
        SentryGlobalEventProcessor()
    }
    private var _replayRecoveryIdleGate: SentryReplayRecoveryIdleGate?
    @objc public var replayRecoveryIdleGate: SentryReplayRecoveryIdleGate {
        get { getLazyVar(\._replayRecoveryIdleGate) { SentryReplayRecoveryIdleGate() } }
        set { _replayRecoveryIdleGate = newValue }
    }
    private var _appStateManager: SentryAppStateManager?
    @objc public lazy var appStateManager = getLazyVar(\._appStateManager) {
        let release = self.startOptions?.releaseName
        return SentryAppStateManager(releaseName: release, dependencies: self)
    }
    #if !SDK_V10
    private var anrTracker: SentryANRTracker?
    @objc public func getANRTracker(_ timeout: TimeInterval) -> SentryANRTracker {
        getLazyVar(\.anrTracker) {
            // A timeout of 0 or less would make the tracker thread spin in a busy loop.
            var safeTimeout = timeout
            if safeTimeout <= 0 {
                SentrySDKLog.warning("Invalid ANRTracked timeout interval: The value must be greater than 0.")
                safeTimeout = Options.defaultAppHangTimeoutInterval
            }
        #if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
            return SentryANRTracker(helper: SentryANRTrackerV2(timeoutInterval: safeTimeout))
        #else
            return SentryANRTracker(helper: SentryANRTrackerV1(timeoutInterval: safeTimeout))
        #endif
        }
    }
    #endif

    func getCoreDataTracker(_ options: Options) -> SentryCoreDataTrackerProtocol {
        let threadInspector = SentryDefaultThreadInspector(options: options)
        return SentryCoreDataTracker(threadInspector: threadInspector)
    }

#if SDK_V10
    private var kscrashInstaller: SentryKSCrash.Installer?
    func getKSCrashInstaller() -> SentryKSCrash.Installer {
        getLazyVar(\.kscrashInstaller) {
            SentryKSCrash.Installer(
                startupCrashFlush: SentryStartupCrashFlush(idleGate: replayRecoveryIdleGate)
            )
        }
    }

    private var _kscrashQuery: SentryKSCrash.Query?
    @objc public lazy var kscrashQuery: SentryKSCrash.Query = getLazyVar(\._kscrashQuery) {
        SentryKSCrash.Query(installer: getKSCrashInstaller())
    }

#endif
}
// swiftlint:enable type_body_length

#if os(iOS) && !SENTRY_NO_UI_FRAMEWORK
extension SentryDependencyContainer: ScreenshotSourceProvider { }
#if !SDK_V10
extension SentryDependencyContainer: WindowFactoryProvider {
    var windowFactory: SentryUserFeedbackWindowFactory {
#if DEBUG // Test support.
        if let override = windowFactoryOverride {
            return override
        }
#endif // DEBUG
        return SentryUserFeedbackWidget.defaultWindowFactory
    }
}
#endif // !SDK_V10
#endif // os(iOS) && !SENTRY_NO_UI_FRAMEWORK

protocol ClientProvider {
    var client: SentryClientInternal? { get }
}

extension SentryDependencyContainer: ClientProvider {
    var client: SentryClientInternal? {
        // Eventually we will want to have the current shared hub to live in the dependency container as well
        // Until then, we proxy the static accessor.
        SentrySDKInternal.currentHub().getClient()
    }
}

protocol Hub {
    func configureScope(_ callback: @escaping (Scope) -> Void)
    func storeEnvelope(_ envelope: SentryEnvelope)
    func captureEnvelope(_ envelope: SentryEnvelope)
    func captureNonTerminatingEnvelope(_ envelope: SentryEnvelope)
    func updateSessionForDroppedEventNonTerminating(unhandled: Bool)
    func captureErrorEvent(event: Event)
    func captureErrorEvent(event: Event, hint: Hint)
    func setTrace(_ traceId: SentryId, spanId: SpanId)
    var currentOptions: Options? { get }
    var options: Options { get }
    var scope: Scope { get }

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
    func getSessionReplayId() -> String?
#endif
}

protocol HubProvider {
    var hub: Hub { get }
}

/// Provides the hub itself, for code that needs one hub for several calls. ``Hub`` resolves the
/// current hub on every call, so two calls can reach different hubs when the SDK restarts in
/// between.
protocol CurrentHubProvider {
    var currentHub: SentryHubInternal { get }
}

/// Provides the hub the SDK currently uses.
///
/// This is a type of its own instead of a conformance of the dependency container, so that what
/// the container creates with it doesn't retain the container.
struct SentrySDKCurrentHubProvider: CurrentHubProvider {
    var currentHub: SentryHubInternal {
        // Eventually we will want to have the current shared hub to live in the dependency container as well
        // Until then, we proxy the static accessor.
        SentrySDKInternal.currentHub()
    }
}

protocol CurrentScopeStorageProvider {
    var currentScopeStorage: SentryCurrentScopeStorage { get }
}

/// DefaultHub is a temporary abstraction around the ``SentryHubInternal.h``
private struct DefaultHub: Hub {
    func configureScope(_ callback: @escaping (Scope) -> Void) {
        SentrySDKInternal.currentHub().configureScope { scope in
            callback(scope)
        }
    }

    func storeEnvelope(_ envelope: SentryEnvelope) {
        SentrySDKInternal.currentHub().store(envelope)
    }

    func captureEnvelope(_ envelope: SentryEnvelope) {
        SentrySDKInternal.currentHub().capture(envelope)
    }

    func captureNonTerminatingEnvelope(_ envelope: SentryEnvelope) {
        SentrySDKInternal.currentHub().captureNonTerminating(envelope)
    }

    func updateSessionForDroppedEventNonTerminating(unhandled: Bool) {
        SentrySDKInternal.currentHub().updateSessionForDroppedEventNonTerminating(unhandled: unhandled)
    }

    func captureErrorEvent(event: Event) {
        SentrySDKInternal.currentHub().captureErrorEvent(event: event)
    }

    func captureErrorEvent(event: Event, hint: Hint) {
        SentrySDKInternal.currentHub().captureErrorEvent(event, withHint: hint)
    }

    func setTrace(_ traceId: SentryId, spanId: SpanId) {
        SentrySDKInternal.currentHub().configureScope { scope in
            scope.setPropagationContext(traceId: traceId, spanId: spanId)
        }
    }

    var currentOptions: Options? {
        SentryDependencyContainer.sharedInstance().startOptions
    }

    var options: Options {
        SentrySDKInternal.currentHub().getClient()?.getOptions() as? Options ?? Options()
    }

    var scope: Scope {
        SentrySDKInternal.currentHub().scope
    }

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
    func getSessionReplayId() -> String? {
        SentrySDKInternal.currentHub().getSessionReplayId()
    }
#endif
}

extension SentryDependencyContainer: HubProvider {
    var hub: Hub { DefaultHub() }
}

extension SentryDependencyContainer: CurrentScopeStorageProvider {}

protocol DateProviderProvider {
    var dateProvider: SentryCurrentDateProvider { get }
}
extension SentryDependencyContainer: DateProviderProvider {}

protocol CurrentRunProvider {
    var currentRun: SentryCurrentRun { get }
}
extension SentryDependencyContainer: CurrentRunProvider {}

extension SentryDependencyContainer: AutoSessionTrackingProvider { }

#if SDK_V10
extension SentryDependencyContainer: SentryKSCrash.InstallerProvider {}
extension SentryDependencyContainer: SentryKSCrash.QueryProvider {}
#endif

protocol FileIOTrackerProvider {
    var fileIOTracker: SentryFileIOTracker { get }
}

protocol NSDataSwizzlingProvider {
    var nsDataSwizzling: SentryNSDataSwizzling { get }
}

protocol NSFileManagerSwizzlingProvider {
    var nsFileManagerSwizzling: SentryNSFileManagerSwizzling { get }
}

extension SentryDependencyContainer: FileIOTrackerProvider { }
extension SentryDependencyContainer: NSDataSwizzlingProvider { }
extension SentryDependencyContainer: NSFileManagerSwizzlingProvider { }

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
protocol FramesTrackingProvider {
    var framesTracker: SentryFramesTracker { get }
    func makeFrameSource(options: Options?) -> SentryFrameSource
}

extension SentryDependencyContainer: FramesTrackingProvider { }
#endif

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
protocol ScreenshotIntegrationProvider {
    var screenshotSource: SentryScreenshotSource? { get }
}

extension SentryDependencyContainer: ScreenshotIntegrationProvider { }
#endif

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
protocol ViewHierarchyProviderProvider {
    var viewHierarchyProvider: SentryViewHierarchyProvider? { get }
}

extension SentryDependencyContainer: ViewHierarchyProviderProvider { }
#endif

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
protocol SessionReplayCaptureSchedulerProvider {
    var sessionReplayCaptureScheduler: SentrySessionReplayRunLoopCaptureScheduler { get }
}

extension SentryDependencyContainer: SessionReplayCaptureSchedulerProvider { }

protocol SessionReplayBreadcrumbConverterProvider {
    var sessionReplayBreadcrumbConverter: SentryReplayBreadcrumbConverter { get }
}

extension SentryDependencyContainer: SessionReplayBreadcrumbConverterProvider { }

protocol ReplayIntegrationProvider {
    func getReplayIntegration() -> SentrySessionReplayIntegration?
}

private struct DefaultReplayIntegrationProvider: ReplayIntegrationProvider {
    func getReplayIntegration() -> SentrySessionReplayIntegration? {
        SentrySDKInternal.currentHub().getInstalledIntegration(
            SentrySessionReplayIntegration.self
        ) as? SentrySessionReplayIntegration
    }
}

protocol ReplayIntegrationProviderProvider {
    var replayIntegrationProvider: ReplayIntegrationProvider { get }
}

extension SentryDependencyContainer: ReplayIntegrationProviderProvider {
    var replayIntegrationProvider: ReplayIntegrationProvider { DefaultReplayIntegrationProvider() }
}
#endif

protocol ExtraContextProviderProvider {
    var extraContextProvider: SentryExtraContextProvider { get }
}
extension SentryDependencyContainer: ExtraContextProviderProvider { }

protocol SdkMetadataProvider {
    var sdkName: String { get nonmutating set }
    var sdkVersion: String { get nonmutating set }
}

struct DefaultSdkMetadataProvider: SdkMetadataProvider {
    var sdkName: String {
        get { SentryMeta.sdkName }
        nonmutating set { SentryMeta.sdkName = newValue }
    }
    var sdkVersion: String {
        get { SentryMeta.versionString }
        nonmutating set { SentryMeta.versionString = newValue }
    }
}

protocol SdkMetadataProviderProvider {
    var sdkMetadataProvider: SdkMetadataProvider { get }
}

extension SentryDependencyContainer: SdkMetadataProviderProvider {
    var sdkMetadataProvider: SdkMetadataProvider { DefaultSdkMetadataProvider() }
}

protocol SdkPackagesProvider {
    func addPackage(name: String, version: String)
}

struct DefaultSdkPackagesProvider: SdkPackagesProvider {
    func addPackage(name: String, version: String) {
        SentryExtraPackages.addPackageName(name, version: version)
    }
}

protocol SdkPackagesProviderProvider {
    var sdkPackagesProvider: SdkPackagesProvider { get }
}

extension SentryDependencyContainer: SdkPackagesProviderProvider {
    var sdkPackagesProvider: SdkPackagesProvider { DefaultSdkPackagesProvider() }
}

protocol InstallationIdProvider {
    var installationID: String { get }
}

struct DefaultInstallationIdProvider: InstallationIdProvider {
    var installationID: String {
        let options = SentrySDKInternal.currentHub().getClient()?.getOptions() as? Options ?? Options()
        return SentryInstallation.id(withCacheDirectoryPath: options.cacheDirectoryPath)
    }
}

protocol InstallationIdProviderProvider {
    var installationIdProvider: InstallationIdProvider { get }
}

extension SentryDependencyContainer: InstallationIdProviderProvider {
    var installationIdProvider: InstallationIdProvider { DefaultInstallationIdProvider() }
}

protocol NotificationCenterProvider {
    var notificationCenterWrapper: SentryNSNotificationCenterWrapper { get }
}
extension SentryDependencyContainer: NotificationCenterProvider {}

protocol RateLimitsProvider {
    var rateLimits: RateLimits { get }
}
extension SentryDependencyContainer: RateLimitsProvider {}

protocol CurrentDateProvider {
    var dateProvider: SentryCurrentDateProvider { get }
}
extension SentryDependencyContainer: CurrentDateProvider {}

protocol RandomProvider {
    var random: SentryRandomProtocol { get }
}
extension SentryDependencyContainer: RandomProvider {}

protocol FileManagerProvider {
    var fileManager: SentryFileManager? { get }
}
extension SentryDependencyContainer: FileManagerProvider {}

protocol ReachabilityProvider {
    var reachability: SentryReachability { get }
}
extension SentryDependencyContainer: ReachabilityProvider {}

protocol DebuggerStatusProviderProvider {
    var debuggerStatusProvider: SentryDebuggerStatusProvider { get }
}
extension SentryDependencyContainer: DebuggerStatusProviderProvider {}

protocol SysctlProvider {
    var sysctlWrapper: SentrySysctl { get }
}
extension SentryDependencyContainer: SysctlProvider {}

protocol CrashReporterStateProvider {
    var activeCrashReporterState: SentryCrashReporterState { get }
}
extension SentryDependencyContainer: CrashReporterStateProvider {}

protocol EventSourceSinkProvider {
    var eventSourceSink: SentryEventSourceSink { get }
}
extension SentryDependencyContainer: EventSourceSinkProvider {}

/// Provides the crash handler's side of the event source protocol, because its Objective-C report
/// processor can't use `SentryEventSourceSink`. Swift event sources use `EventSourceSinkProvider`.
protocol CrashHandlerEventSourceProvider {
    var crashHandlerEventSource: SentryCrashHandlerEventSource { get }
}
extension SentryDependencyContainer: CrashHandlerEventSourceProvider {}

protocol GlobalEventProcessorProvider {
    var globalEventProcessor: SentryGlobalEventProcessor { get }
}
extension SentryDependencyContainer: GlobalEventProcessorProvider {}

extension SentryDependencyContainer: ReplayRecoveryIdleGateProvider {}

protocol DispatchQueueWrapperProvider {
    var dispatchQueueWrapper: SentryDispatchQueueWrapper { get }
}
extension SentryDependencyContainer: DispatchQueueWrapperProvider {}
extension SentryDependencyContainer: SentryMetricsIntegrationDependencies {}

protocol ApplicationProvider {
    func application() -> SentryApplication?
}
extension SentryDependencyContainer: ApplicationProvider {}

#if os(iOS) && !targetEnvironment(macCatalyst) && !SENTRY_NO_UI_FRAMEWORK
protocol HingeObserverProvider {
    var hingeObserver: SentryHingeObserver { get }
}
extension SentryDependencyContainer: HingeObserverProvider {}
#endif // os(iOS) && !targetEnvironment(macCatalyst) && !SENTRY_NO_UI_FRAMEWORK

protocol DispatchFactoryProvider {
    var dispatchFactory: SentryDispatchFactory { get }
}
extension SentryDependencyContainer: DispatchFactoryProvider {}

protocol ExtensionDetectorProvider {
    var extensionDetector: SentryExtensionDetector { get }
}
extension SentryDependencyContainer: ExtensionDetectorProvider { }

protocol DebugImageProvider {
    var debugImageProvider: SentryDebugImageProvider { get }
}
extension SentryDependencyContainer: DebugImageProvider { }

protocol BinaryImageCacheProvider {
    var binaryImageCache: SentryBinaryImageCache { get }
}
extension SentryDependencyContainer: BinaryImageCacheProvider { }

protocol BreadcrumbDeserializer {
    func breadcrumb(from dictionary: [String: Any]) -> Breadcrumb
}

struct DefaultBreadcrumbDeserializer: BreadcrumbDeserializer {
    func breadcrumb(from dictionary: [String: Any]) -> Breadcrumb {
        Breadcrumb(dictionary: dictionary)
    }
}

protocol BreadcrumbDeserializerProvider {
    var breadcrumbDeserializer: BreadcrumbDeserializer { get }
}

extension SentryDependencyContainer: BreadcrumbDeserializerProvider {
    var breadcrumbDeserializer: BreadcrumbDeserializer { DefaultBreadcrumbDeserializer() }
}

protocol UserDeserializer {
    func user(from dictionary: [String: Any]) -> User
}

struct DefaultUserDeserializer: UserDeserializer {
    func user(from dictionary: [String: Any]) -> User {
        User(dictionary: dictionary)
    }
}

protocol UserDeserializerProvider {
    var userDeserializer: UserDeserializer { get }
}

extension SentryDependencyContainer: UserDeserializerProvider {
    var userDeserializer: UserDeserializer { DefaultUserDeserializer() }
}

protocol OptionsDeserializer {
    func options(from dictionary: [String: Any]) throws -> Options
}

struct DefaultOptionsDeserializer: OptionsDeserializer {
    func options(from dictionary: [String: Any]) throws -> Options {
        try Options(dictionary: dictionary)
    }
}

protocol OptionsDeserializerProvider {
    var optionsDeserializer: OptionsDeserializer { get }
}

extension SentryDependencyContainer: OptionsDeserializerProvider {
    var optionsDeserializer: OptionsDeserializer { DefaultOptionsDeserializer() }
}

protocol ThreadInspectorProvider {
    var threadInspector: SentryThreadInspector { get }
}
extension SentryDependencyContainer: ThreadInspectorProvider { }

#if !SDK_V10
protocol ANRTrackerBuilder {
    func getANRTracker(_ interval: TimeInterval) -> SentryANRTracker
}
extension SentryDependencyContainer: ANRTrackerBuilder { }
#endif

protocol ProcessInfoProvider {
    var processInfoWrapper: SentryProcessInfoSource { get }
}
extension SentryDependencyContainer: ProcessInfoProvider { }

protocol AppStateManagerProvider {
    var appStateManager: SentryAppStateManager { get }
}
extension SentryDependencyContainer: AppStateManagerProvider { }

protocol PreviousRunSessionFinalizerBuilder {
    func getPreviousRunSessionFinalizer(
        options: Options,
        crashedLastLaunch: Bool,
        activeDurationSinceLastCrash: TimeInterval
    ) -> PreviousRunSessionFinalizer?
}
extension SentryDependencyContainer: PreviousRunSessionFinalizerBuilder {}

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
protocol WatchdogTerminationTrackerBuilder {
    func getWatchdogTerminationTracker(_ options: Options) -> SentryWatchdogTerminationTracker?
}
extension SentryDependencyContainer: WatchdogTerminationTrackerBuilder {}

protocol WatchdogTerminationAttributesProcessorProvider {
    var watchdogTerminationAttributesProcessor: SentryWatchdogTerminationAttributesProcessor { get }
}
extension SentryDependencyContainer: WatchdogTerminationAttributesProcessorProvider {}

protocol WatchdogTerminationBreadcrumbProcessorProvider {
    func getWatchdogTerminationBreadcrumbProcessor(_ options: Options) -> SentryWatchdogTerminationBreadcrumbProcessor?
}
extension SentryDependencyContainer: WatchdogTerminationBreadcrumbProcessorProvider {}
#endif

protocol NetworkTrackerProvider {
    var networkTracker: SentryNetworkTrackerProtocol { get }
}
extension SentryDependencyContainer: NetworkTrackerProvider {}

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
protocol SentryUIDeviceWrapperProvider {
    var uiDeviceWrapper: SentryUIDeviceWrapper { get }
}

extension SentryDependencyContainer: SentryUIDeviceWrapperProvider {}

protocol UIViewControllerPerformanceTrackerProvider {
    var uiViewControllerPerformanceTracker: SentryUIViewControllerPerformanceTracker { get }
}
extension SentryDependencyContainer: UIViewControllerPerformanceTrackerProvider {}

protocol UIViewControllerSwizzlingBuilder {
    func getUIViewControllerSwizzlingBuilder(_ options: Options) -> SentryUIViewControllerSwizzling
}
extension SentryDependencyContainer: UIViewControllerSwizzlingBuilder {}

protocol SentryEventTrackerBuilder {
    func getUIEventTracker(_ options: Options) -> SentryUIEventTracker
}
extension SentryDependencyContainer: SentryEventTrackerBuilder {}

protocol SentryAppStartTrackerBuilder {
    func getAppStartTracker(_ options: Options) -> SentryAppStartTracker
}
extension SentryDependencyContainer: SentryAppStartTrackerBuilder {}
#endif // (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK

protocol SentryCoreDataTrackerBuilder {
    func getCoreDataTracker(_ options: Options) -> SentryCoreDataTrackerProtocol
}
extension SentryDependencyContainer: SentryCoreDataTrackerBuilder {}

protocol AppHangTrackerProvider {
    var appHangTracker: SentryAppHangTracker { get }
}
extension SentryDependencyContainer: AppHangTrackerProvider { }

protocol AppHangProfilerBuilder {
    func capturePendingAppHangs()
    func getAppHangProfiler(interval: TimeInterval, maxDuration: TimeInterval, onFinished: @escaping SentryAppHangProfiler.Completion) -> SentryAppHangProfiler
}
extension SentryDependencyContainer: AppHangProfilerBuilder { }

//swiftlint:enable file_length missing_docs
