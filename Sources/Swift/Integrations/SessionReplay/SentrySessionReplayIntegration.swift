// swiftlint:disable missing_docs file_length
internal import _SentryPrivate

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
import UIKit

typealias SessionReplayIntegrationScope = NotificationCenterProvider & RateLimitsProvider & CurrentDateProvider & RandomProvider & FileManagerProvider & DebuggerStatusProviderProvider & ReachabilityProvider & GlobalEventProcessorProvider & DispatchQueueWrapperProvider & ApplicationProvider & DispatchFactoryProvider & SessionReplayCaptureSchedulerProvider & SessionReplayBreadcrumbConverterProvider & ReplayRecoveryIdleGateProvider

// This is static because it will be used for swizzling and would cause retain cycles
private var touchTracker: SentryTouchTracker?

// swiftlint:disable type_body_length
// This class should be final but we are subclassing it in tests
@_spi(Private) @objc
public class SentrySessionReplayIntegration: NSObject, SwiftIntegration, SentrySessionReplayDelegate, SentrySessionListener, SentryReachabilityObserver {
    
    // MARK: - Properties
    var replayProcessingQueue: SentryDispatchQueueWrapper
    var replayAssetWorkerQueue: SentryDispatchQueueWrapper
    @objc public var sessionReplay: SentrySessionReplay?
    @objc public let viewPhotographer: SentryViewPhotographer
    
    private let replayOptions: SentryReplayOptions
    private let rateLimits: RateLimits
    private let random: SentryRandomProtocol
    private let captureScheduler: SentrySessionReplayRunLoopCaptureScheduler
    private var startedAsFullSession = false
    private let experimentalOptions: SentryExperimentalOptions
    private let notificationCenter: SentryNSNotificationCenterWrapper
    private var currentScreenshotProvider: SentryViewScreenshotProvider?
    private var breadcrumbConverter: SentryReplayBreadcrumbConverter
    private var previewView: SentryMaskingPreviewView?
    #if SDK_V10
    private let privacyOptions: SentryPrivacyOptions
    #endif // SDK_V10
    private let dateProvider: SentryCurrentDateProvider
    private let debuggerStatusProvider: SentryDebuggerStatusProvider
    private let replayFileManager: SessionReplayFileManager
    private var replayRecovery: SessionReplayRecovery?
    private var backgroundForegroundObserver: SentrySessionReplayBackgroundForegroundObserver?

    private let isManuallyPaused = SentryMutex(false)
    /// The id of the replay that is current, i.e. the one the global crash-sync info was last started
    /// for. Segments arrive on the processing queue, so this is guarded instead of reading `sessionReplay`.
    private let currentReplayId = SentryMutex<SentryId?>(nil)
    /// Tags set by hybrid SDKs through ``setReplayTags(_:)``. Kept here because hybrid SDKs set them
    /// during SDK init, before any replay session exists, and every new session must pick them up.
    private let replayTags = SentryMutex<[String: Any]?>(nil)

    /// Getter to get the current application at runtime
    ///
    /// When initializing the Sentry SDK from ``SwiftUI/App.init`` the ``UIKit/UIApplication.shared`` returns `nil`, therefore we need to
    /// dynamically get it later, even if the application is not changing during the life-time of the app
    private let getApplication: () -> SentryApplication?

    /// Indicates that session replay should start once the SDK can resolve a usable application
    /// window. This is needed because SDK startup can run before `UIApplication.shared` or a
    /// foreground scene window is available; lifecycle notifications should retry startup while this
    /// flag is set. Clear it when the pending start is no longer valid, such as on session end,
    /// manual stop, or replay rate limiting.
    private var isPendingStart = false

    @objc public static var name: String { "SentrySessionReplayIntegration" }

    // MARK: - Initialization

    required convenience init?(with options: Options, dependencies: SentryDependencyContainer) {
        self.init(nonOptionalWith: options, dependencies: dependencies)
    }
    
    @objc
    public convenience init(forManualUseWith options: Options, dependencies: SentryDependencyContainer) {
        self.init(nonOptionalWith: options, dependencies: dependencies)
        startWithOptions(
            options.sessionReplay,
            experimentalOptions: options.experimental,
            fullSession: true
        )
    }
    
    init(nonOptionalWith options: Options, dependencies: SessionReplayIntegrationScope) {
        self.replayOptions = options.sessionReplay
        #if SDK_V10
        self.privacyOptions = options.privacy
        #endif // SDK_V10
        self.experimentalOptions = options.experimental
        self.notificationCenter = dependencies.notificationCenterWrapper
        self.rateLimits = dependencies.rateLimits
        self.dateProvider = dependencies.dateProvider
        self.random = dependencies.random
        self.captureScheduler = dependencies.sessionReplayCaptureScheduler
        self.debuggerStatusProvider = dependencies.debuggerStatusProvider
        self.getApplication = dependencies.application
        self.breadcrumbConverter = dependencies.sessionReplayBreadcrumbConverter

        self.replayFileManager = SessionReplayFileManager(
            fileManager: dependencies.fileManager,
            sharedDispatchQueue: dependencies.dispatchQueueWrapper
        )
        
        self.viewPhotographer = Self.createViewPhotographer(options: options, dateProvider: dependencies.dateProvider)
        (self.replayProcessingQueue, self.replayAssetWorkerQueue) = Self.createDispatchQueues(dependencies: dependencies)
        
        super.init()

        self.backgroundForegroundObserver = SentrySessionReplayBackgroundForegroundObserver(integration: self)
        
        self.replayRecovery = SessionReplayRecovery(
            replayOptions: replayOptions,
            random: random,
            replayProcessingQueue: replayProcessingQueue,
            replayAssetWorkerQueue: replayAssetWorkerQueue,
            replayFileManager: replayFileManager,
            breadcrumbConverter: breadcrumbConverter,
            idleGate: dependencies.replayRecoveryIdleGate
        )
        
        setupTouchTrackerIfNeeded(options: options)
        replayFileManager.moveCurrentReplay()
        replayFileManager.cleanUp()
        registerEventProcessor(dependencies: dependencies)
        
        SentrySDKInternal.currentHub().registerSessionListener(self)
        dependencies.reachability.add(self)

        // Create observers of the application lifecycle for UIKit and SwiftUI
        notificationCenter.addObserver(self, selector: #selector(applicationDidBecomeActiveHandler), name: UIApplication.didBecomeActiveNotification, object: nil)
        notificationCenter.addObserver(self, selector: #selector(sceneDidActivateHandler), name: UIScene.didActivateNotification, object: nil)
    }

    public func uninstall() {
        SentrySDKLog.debug("[Session Replay] Uninstalling")
        isPendingStart = false
        notificationCenter.removeObserver(self, name: UIScene.didActivateNotification, object: nil)
        notificationCenter.removeObserver(self, name: UIApplication.didBecomeActiveNotification, object: nil)
        SentrySDKInternal.currentHub().unregisterSessionListener(self)
        stopCurrentReplay()
        touchTracker = nil
    }

    deinit {
        SentrySDKLog.debug("[Session Replay] Deinit")
        uninstall()
    }
    
    // MARK: - Initialization Helpers
    
    private static func createViewPhotographer(options: Options, dateProvider: SentryCurrentDateProvider) -> SentryViewPhotographer {
        var viewRenderer: SentryViewRenderer
        
        if options.sessionReplay.enableViewRendererV2 {
            SentrySDKLog.debug("[Session Replay] Setting up view renderer v2, fast view rendering: \(options.sessionReplay.enableFastViewRendering)")
            viewRenderer = SentryViewRendererV2(enableFastViewRendering: options.sessionReplay.enableFastViewRendering)
        } else {
            SentrySDKLog.debug("[Session Replay] Setting up default view renderer")
            viewRenderer = SentryDefaultViewRenderer()
        }
        // We are using the flag for the view renderer V2 also for the mask renderer V2, as it would
        // just introduce another option without affecting the SDK user experience.
        #if SDK_V10
        let redactOptions = options.privacy
        #else
        let redactOptions = options.sessionReplay
        #endif // SDK_V10
        return SentryViewPhotographer(
            renderer: viewRenderer,
            redactOptions: redactOptions,
            enableMaskRendererV2: options.sessionReplay.enableViewRendererV2,
            dateProvider: dateProvider
        )
    }
    
    private static func createDispatchQueues(dependencies: SessionReplayIntegrationScope) -> (processing: SentryDispatchQueueWrapper, assetWorker: SentryDispatchQueueWrapper) {
        // The asset worker queue handles video and frames data (priority -1).
        // The processing queue waits for asset worker to finish - must have lower priority (-2) to avoid deadlock.
        let assetWorkerQueue = dependencies.dispatchFactory.createUtilityQueue("io.sentry.session-replay.asset-worker", relativePriority: -1)
        let processingQueue = dependencies.dispatchFactory.createUtilityQueue("io.sentry.session-replay.processing", relativePriority: -2)
        return (processingQueue, assetWorkerQueue)
    }
    
    private func setupTouchTrackerIfNeeded(options: Options) {
        guard options.enableSwizzling else { return }
        SentrySDKLog.debug("[Session Replay] Setting up touch tracker, scale: \(replayOptions.sizeScale)")
        touchTracker = SentryTouchTracker(dateProvider: dateProvider, scale: options.sessionReplay.sizeScale)
        SentrySwizzleWrapperHelper.swizzleSendEvent { event in
            guard let event = event else { return }
            touchTracker?.trackTouchFrom(event: event)
        }
    }
    
    private func registerEventProcessor(dependencies: SessionReplayIntegrationScope) {
        dependencies.globalEventProcessor.add { [weak self] event in
            guard let self = self else { return event }
            // Feedback capture resolves its replay before processing, including the form's
            // opening-time association. Do not replace it with the current session's ID.
            if event.type == SentryEnvelopeItemTypes.feedback {
                return event
            }
            if event.isFatalEvent {
                // A crash belongs to the previous session, which is recovered and sent separately.
                // Don't register its trace on the current session's replay: the crash's persisted
                // trace would be attached to the wrong (new) segment while the recovered replay
                // never receives it.
                self.replayRecovery?.resumePreviousSessionReplay(event)
            } else if !event.isFromPreviousProcess {
                // Events from a previous process, such as MetricKit diagnostics delivered on a
                // later launch, weren't recorded by the current replay, so they get no replay
                // context and don't register their trace on it.
                //
                // Associate the event's trace with the recording replay segment (#7964), so replays
                // can be searched by trace ID. Skip replay_video events, which carry no trace of
                // their own.
                if event.type != SentryEnvelopeItemTypes.replayVideo,
                    let traceId = traceId(for: event) {
                    self.sessionReplay?.registerTraceId(traceId)
                }
                self.sessionReplay?.captureReplayFor(event: event)
            }
            return event
        }
    }

    /// The trace ID an event belongs to, for associating it with the replay segment.
    ///
    /// Transactions are read from their own trace because, after the tracer leaves the scope,
    /// the event's `context["trace"]` may hold the idle propagation trace instead. Other events
    /// (e.g. errors) carry the correct trace in their context, populated by the scope before
    /// processors run.
    private func traceId(for event: Event) -> SentryId? {
        if let transaction = event as? Transaction {
            return transaction.trace.traceId
        }
        guard let traceContext = event.context?["trace"] as? [String: Any],
              let hexString = traceContext["trace_id"] as? String else {
            return nil
        }
        let traceId = SentryId(uuidString: hexString)
        return traceId == SentryId.empty ? nil : traceId
    }

    // MARK: - Session Listener

    public func sentrySessionStarted(session: SentrySession) {
        SentrySDKLog.debug("[Session Replay] Session started")
        startSession()
    }

    public func sentrySessionEnded(session: SentrySession) {
        SentrySDKLog.debug("[Session Replay] Session ended")
        cancelPendingStartAndStopCurrentReplay()
    }

    private func startSession() {
        SentrySDKLog.debug("[Session Replay] Starting session")
        stopCurrentReplay()
        startedAsFullSession = random.nextNumber() < Double(replayOptions.sessionSampleRate)

        if !startedAsFullSession && replayOptions.onErrorSampleRate == 0 {
            SentrySDKLog.debug("[Session Replay] Not full session and onErrorSampleRate is 0, not starting session")
            isPendingStart = false
            return
        }

        isPendingStart = true
        runReplayForAvailableWindow()
    }

    private func runReplayForAvailableWindow() {
        // Lifecycle notifications are long-lived retry triggers, so only act when a sampled or
        // manual start request explicitly marked replay startup as pending.
        guard isPendingStart else {
            return
        }
        // If replay already started between the pending request and this retry, clear the pending
        // state so later lifecycle notifications do not create another replay instance.
        guard sessionReplay == nil else {
            isPendingStart = false
            return
        }
        // SwiftUI can initialize the SDK before UIApplication.shared is available, so resolve the
        // application lazily on every retry instead of keeping the value from integration init.
        guard let application = getApplication() else {
            return SentrySDKLog.debug("[Session Replay] Cannot get application, not starting replay")
        }
        // getWindows() centralizes the foreground scene and app delegate fallback logic. If no
        // window exists yet, keep the pending start and wait for the next lifecycle notification.
        guard let window = application.getWindows()?.first else {
            SentrySDKLog.debug("[Session Replay] Waiting for a window to be available to start replay")
            return
        }
        // Clear before starting so any synchronous callbacks or later lifecycle notifications cannot
        // re-enter this path and create a second replay for the same pending request.
        isPendingStart = false

        SentrySDKLog.debug("[Session Replay] Running replay for available window")
        startReplayForWindow(window: window)
    }

    private func startReplayForWindow(window: UIWindow) {
        startWithOptions(
            replayOptions: replayOptions,
            experimentalOptions: experimentalOptions,
            screenshotProvider: currentScreenshotProvider ?? viewPhotographer,
            breadcrumbConverter: breadcrumbConverter,
            fullSession: startedAsFullSession,
            rootView: window
        )
    }

    @objc private func applicationDidBecomeActiveHandler(_ notification: Notification) {
        SentrySDKLog.debug("[Session Replay] Application did become active, starting replay")
        runReplayForAvailableWindow()
    }

    @objc private func sceneDidActivateHandler(_ notification: Notification) {
        SentrySDKLog.debug("[Session Replay] Scene is available, starting replay")
        runReplayForAvailableWindow()
    }

    // MARK: - Session Replay Setup

    func startWithOptions(_ replayOptions: SentryReplayOptions, experimentalOptions: SentryExperimentalOptions, fullSession: Bool) {
        guard let rootView = getApplication()?.getWindows()?.first else {
            SentrySDKLog.warning("Failed to start session replay, no root window found")
            return
        }
        startWithOptions(
            replayOptions: replayOptions,
            experimentalOptions: experimentalOptions,
            screenshotProvider: currentScreenshotProvider ?? viewPhotographer,
            breadcrumbConverter: breadcrumbConverter,
            fullSession: fullSession,
            rootView: rootView
        )
    }

    private func startWithOptions(
        replayOptions: SentryReplayOptions,
        experimentalOptions: SentryExperimentalOptions,
        screenshotProvider: SentryViewScreenshotProvider,
        breadcrumbConverter: SentryReplayBreadcrumbConverter,
        fullSession: Bool,
        rootView: UIView
    ) {
        SentrySDKLog.debug("[Session Replay] Starting session")
        guard let sessionDocs = replayFileManager.createSessionDirectory() else {
            SentrySDKLog.warning("[Session Replay] Failed to create session direcotry, cancelling starting session")
            return
        }
        
        let replayMaker = createReplayMaker(outputPath: sessionDocs.path, fullSession: fullSession)
        let newSessionReplay = SentrySessionReplay(
            replayOptions: replayOptions, replayFolderPath: sessionDocs, screenshotProvider: screenshotProvider,
            replayMaker: replayMaker, breadcrumbConverter: breadcrumbConverter, touchTracker: touchTracker,
            dateProvider: dateProvider, delegate: self, captureScheduler: captureScheduler)

        #if SDK_V10
        newSessionReplay.privacyOptions = privacyOptions
        #endif // SDK_V10
        newSessionReplay.replayTags = replayTags.withLock { $0 }
        self.sessionReplay = newSessionReplay
        touchTracker?.enable()
        newSessionReplay.start(rootView: rootView, fullSession: fullSession)
        addBackgroundForegroundObservers()
        if isManuallyPaused.withLock({ $0 }) || getApplication()?.mainThread_isActive == false {
            newSessionReplay.pause()
        }
        
        if let replayId = newSessionReplay.sessionReplayId {
            // Under the lock, so a segment check in `sessionReplayNewSegment` can't interleave with the reset.
            currentReplayId.withLock {
                replayFileManager.saveCurrentSessionInfo(
                    replayId,
                    path: sessionDocs.path,
                    options: replayOptions,
                    replayType: fullSession ? .session : .buffer
                )
                $0 = replayId
            }
        }
    }
    
    private func createReplayMaker(outputPath: String, fullSession: Bool) -> SentryOnDemandReplay {
        let replayMaker = SentryOnDemandReplay(outputPath: outputPath, processingQueue: replayProcessingQueue, assetWorkerQueue: replayAssetWorkerQueue)
        replayMaker.bitRate = replayOptions.replayBitRate
        replayMaker.videoScale = replayOptions.sizeScale
        replayMaker.frameRate = Int(replayOptions.frameRate)
        // The cache should be at least the amount of frames fitting into the session segment duration
        // plus one frame to ensure that the last frame is not dropped.
        let duration = Int(fullSession ? replayOptions.sessionSegmentDuration : replayOptions.errorReplayDuration)
        replayMaker.cacheMaxSize = UInt((duration * Int(replayOptions.frameRate)) + 1)
        return replayMaker
    }

    // MARK: - Notification Observers
    
    private func addBackgroundForegroundObservers() {
        guard let observer = backgroundForegroundObserver else {
            return
        }

        // The deferred-start retry observers are registered on `self` in init and intentionally
        // live until uninstall. Session replay also needs a `didBecomeActive` observer for
        // pause/resume, but `removeObserver(observer, name:object:)` removes every selector
        // registered for that observer and notification name. Use a separate observer identity for
        // replay-lifetime pause/resume so removing it cannot unregister the pending-start retry
        // path on `self`.
        removeBackgroundForegroundObservers()
        notificationCenter.addObserver(observer, selector: #selector(SentrySessionReplayBackgroundForegroundObserver.pause(_:)), name: UIApplication.didEnterBackgroundNotification, object: nil)
        notificationCenter.addObserver(observer, selector: #selector(SentrySessionReplayBackgroundForegroundObserver.resume(_:)), name: UIApplication.didBecomeActiveNotification, object: nil)
    }
    
    private func removeBackgroundForegroundObservers() {
        guard let observer = backgroundForegroundObserver else {
            return
        }

        notificationCenter.removeObserver(observer, name: UIApplication.didEnterBackgroundNotification, object: nil)
        notificationCenter.removeObserver(observer, name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    private func cancelPendingStartAndStopCurrentReplay() {
        isPendingStart = false
        stopCurrentReplay()
    }

    private func stopCurrentReplay() {
        sessionReplay?.pause()
        touchTracker?.disable()
        removeBackgroundForegroundObservers()
        // Clear the replay first because the replay ID getter falls back to it when the scope ID is nil.
        // Reversing this order could briefly return the ID of the replay that just stopped.
        sessionReplay = nil
        // Clear the scope's replayId so events captured after a manual stop() are not associated with a
        // replay that is no longer recording. This mirrors sessionReplayEnded(), which is only reached on
        // the maximum-duration teardown path and never for a manual stop().
        SentrySDKInternal.currentHub().configureScope { scope in scope.replayId = nil }
    }

    // MARK: - API Exposed to ObjC
    
    @objc public func pause() {
        SentrySDKLog.debug("[Session Replay] Pausing session")
        isManuallyPaused.withLock { $0 = true }
        sessionReplay?.pause()
    }

    @objc public func resume() {
        SentrySDKLog.debug("[Session Replay] Resuming session")
        isManuallyPaused.withLock { $0 = false }
        guard getApplication()?.mainThread_isActive != false else { return }
        sessionReplay?.resume()
    }

    /// The touch tracker lives as long as this integration, so the pause applies to every replay
    /// started afterwards, and `start()`, `stop()`, and `resume()` don't clear it.
    @objc public func pauseTouchTracking() {
        SentrySDKLog.debug("[Session Replay] Pausing touch tracking")
        touchTracker?.pause()
    }

    @objc public func resumeTouchTracking() {
        SentrySDKLog.debug("[Session Replay] Resuming touch tracking")
        touchTracker?.resume()
    }

    @objc public func start() {
        SentrySDKLog.debug("[Session Replay] Starting session")
        start(fullSession: true)
    }

    @objc public func startBuffering() {
        SentrySDKLog.debug("[Session Replay] Starting buffer")
        start(fullSession: false)
    }

    @objc public func flush() {
        SentrySDKLog.debug("[Session Replay] Flushing session")
        guard let sessionReplay else {
            if isPendingStart {
                startedAsFullSession = true
                return
            }
            return start(fullSession: true, resetManualPause: false)
        }
        sessionReplay.flush()
    }

    private func start(fullSession: Bool, resetManualPause: Bool = true) {
        guard sessionReplay == nil && !isPendingStart else { return }
        if resetManualPause {
            isManuallyPaused.withLock { $0 = false }
        }
        startedAsFullSession = fullSession
        isPendingStart = true
        runReplayForAvailableWindow()
    }

    @objc public func stop() {
        SentrySDKLog.debug("[Session Replay] Stopping session")
        isManuallyPaused.withLock { $0 = false }
        cancelPendingStartAndStopCurrentReplay()
    }

    @objc @discardableResult public func captureReplay() -> Bool {
        SentrySDKLog.debug("[Session Replay] Capturing replay")
        return sessionReplay?.captureReplay() ?? false 
    }

    /// Samples and flushes the active replay for feedback, returning its association when captured.
    @objc public func captureReplayForFeedback() -> SentryId? {
        guard let sessionReplay = sessionReplay else { return nil }
        guard sessionReplay.isFullSession || replayOptions.onErrorSampleRate > 0 else { return nil }
        return sessionReplay.captureForFeedback()
    }

    @objc public func configureReplayWith(_ breadcrumbConverter: SentryReplayBreadcrumbConverter?, screenshotProvider: SentryViewScreenshotProvider?) {
        SentrySDKLog.debug("[Session Replay] Configuring replay")
        if let bc = breadcrumbConverter {
            self.breadcrumbConverter = bc
            replayRecovery?.updateBreadcrumbConverter(bc)
            sessionReplay?.breadcrumbConverter = bc
        }
        if let sp = screenshotProvider {
            currentScreenshotProvider = sp
            sessionReplay?.screenshotProvider = sp
        }
    }

    @objc public func setReplayTags(_ tags: [String: Any]) {
        SentrySDKLog.debug("[Session Replay] Setting replay tags: \(tags)")
        replayTags.withLock { $0 = tags }
        sessionReplay?.replayTags = tags
    }

    /// Registers a trace ID with the current replay segment.
    ///
    /// No-op when no replay is recording. Reachable from hybrid SDKs through
    /// `SentrySDK.internal.replay.registerTraceId(_:)`.
    @objc public func registerReplayTraceId(_ traceId: SentryId) {
        sessionReplay?.registerTraceId(traceId)
    }

    @objc public func showMaskPreview(_ opacity: Float) {
        SentrySDKLog.debug("[Session Replay] Showing mask preview with opacity: \(opacity)")
        guard debuggerStatusProvider.isBeingTraced else {
            SentrySDKLog.debug("[Session Replay] No tracing is active, not showing mask preview")
            return 
        }
        guard let window = getApplication()?.getWindows()?.first else {
            SentrySDKLog.debug("[Session Replay] No UIWindow available to display preview")
            return 
        }
        #if SDK_V10
        if previewView == nil { previewView = SentryMaskingPreviewView(redactOptions: privacyOptions) }
        #else
        if previewView == nil { previewView = SentryMaskingPreviewView(redactOptions: replayOptions) }
        #endif // SDK_V10
        previewView?.opacity = opacity
        previewView?.frame = window.bounds
        if let pv = previewView { window.addSubview(pv) }
    }

    @objc public func hideMaskPreview() { 
        SentrySDKLog.debug("[Session Replay] Hiding mask preview")
        previewView?.removeFromSuperview()
        previewView = nil 
    }

    // MARK: - SentrySessionReplayDelegate
    public func sessionReplayShouldCaptureReplayForError() -> Bool { random.nextNumber() <= Double(replayOptions.onErrorSampleRate) }

    public func sessionReplayNewSegment(replayEvent: SentryReplayEvent, replayRecording: SentryReplayRecording, videoUrl: URL) {
        SentrySDKLog.debug("[Session Replay] New segment with replay event, eventId: \(replayEvent.eventId), segmentId: \(replayEvent.segmentId)")

        if rateLimits.isRateLimitActive(.replay) || rateLimits.isRateLimitActive(.all) {
            // A late segment of a stopped replay (e.g. flush then stop then start) must not stop the
            // replay that replaced it, which may be buffering and would outlive the rate limit.
            guard currentReplayId.withLock({ $0 == replayEvent.eventId }) else { return }
            replayProcessingQueue.dispatchAsyncOnMainQueueIfNotMainThread { [weak self] in
                self?.cancelPendingStartAndStopCurrentReplay()
            }
            return
        }
        guard let timestamp = replayEvent.timestamp else {
            SentrySDKLog.warning("[Session Replay] Could not capture replay event, reason: timestamp is nil")
            return
        }
        SentrySDKInternal.currentHub().captureReplayEvent(replayEvent, replayRecording: replayRecording, video: videoUrl)
        // Likewise, a late segment must not overwrite the crash info of the replay that replaced it.
        currentReplayId.withLock {
            guard $0 == replayEvent.eventId else { return }
            sentrySessionReplaySync_updateInfo(UInt32(replayEvent.segmentId), timestamp.timeIntervalSinceReferenceDate)
        }
    }

    public func sessionReplayStarted(replayId: SentryId) {
        SentrySDKLog.debug("[Session Replay] Session replay started with replayId: \(replayId.sentryIdString)")
        replayFileManager.updateCurrentReplayType(.session, replayId: replayId)
        SentrySDKInternal.currentHub().configureScope { scope in scope.replayId = replayId.sentryIdString }
    }

    public func sessionReplayEnded() {
        SentrySDKLog.debug("[Session Replay] Session replay ended")
        isPendingStart = false
        // Clear the replay first because the replay ID getter falls back to it when the scope ID is nil.
        // Reversing this order could briefly return the ID of the replay that just ended.
        sessionReplay = nil
        SentrySDKInternal.currentHub().configureScope { scope in scope.replayId = nil }
        touchTracker?.disable()
        removeBackgroundForegroundObservers()
    }

    public func breadcrumbsForSessionReplay() -> [Breadcrumb] {
        var result: [Breadcrumb] = []
        SentrySDKInternal.currentHub().configureScope { scope in result = scope.breadcrumbs() }
        return result
    }

    public func currentScreenNameForSessionReplay() -> String? {
        SentrySDKInternal.currentHub().scope.currentScreen ?? getApplication()?.relevantViewControllersNames()?.first
    }

    // MARK: - SentryReachabilityObserver
    public func connectivityChanged(_ connected: Bool, typeDescription: String) {
        SentrySDKLog.debug("[Session Replay] Connectivity changed to: \(connected ? "connected" : "disconnected"), type: \(typeDescription)")
        replayProcessingQueue.dispatchAsyncOnMainQueueIfNotMainThread { [weak self] in
            guard let self else { return }
            if connected {
                let shouldRestartCaptureScheduler = !isManuallyPaused.withLock({ $0 }) && getApplication()?.mainThread_isActive != false
                sessionReplay?.resumeSessionMode(restartCaptureScheduler: shouldRestartCaptureScheduler)
            } else {
                sessionReplay?.pauseSessionMode()
            }
        }
    }

    fileprivate func onAppBackgrounded() {
        sessionReplay?.pause()
    }

    fileprivate func onAppForegrounded() {
        guard !isManuallyPaused.withLock({ $0 }) else { return }
        sessionReplay?.resume()
    }
    
    // MARK: - Test only
#if DEBUG // Test support.
    func replayDirectory() -> URL? { replayFileManager.replayDirectory() }
    
    func moveCurrentReplay() { replayFileManager.moveCurrentReplay() }
    
    func getTouchTracker() -> SentryTouchTracker? { touchTracker }
    
    // Helper function to cast SentrySessionReplayIntegration to SentryIntegrationProtocol
    // Used only for testing with `addInstalledIntegration` or it fails to compile
    func addItselfToSentryHub(hub: SentryHubInternal) {
        hub.addInstalledIntegration(self, name: Self.name)
    }
#endif
}
// swiftlint:enable type_body_length

// NotificationCenter selector observers are removed by observer object and notification name, not by
// selector. Keep replay pause/resume observers on a dedicated object so removing them does not also
// remove `SentrySessionReplayIntegration`'s persistent deferred-start lifecycle observers.
private final class SentrySessionReplayBackgroundForegroundObserver: NSObject {
    weak var integration: SentrySessionReplayIntegration?

    init(integration: SentrySessionReplayIntegration) {
        self.integration = integration
        super.init()
    }

    @objc func pause(_ notification: Notification) {
        integration?.onAppBackgrounded()
    }

    @objc func resume(_ notification: Notification) {
        integration?.onAppForegrounded()
    }
}

#endif // (os(iOS) || os(tvOS)) && !SENTRY_NO_UI_FRAMEWORK
// swiftlint:enable missing_docs file_length
