// swiftlint:disable file_length missing_docs
import Foundation
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
internal import _SentryPrivate
import UIKit

/// Tracks full-session segment boundaries while video rendering happens asynchronously.
///
/// Callers must mutate this only while holding `SentrySessionReplay.lock`.
///
/// Normal flow: a segment due at `5s` returns `0...5s`, marks `5s` as pending, and
/// advances the next segment start only after that video is produced.
///
/// Pause/resume while rendering: if `0...5s` is rendering, pause happens at `6s`,
/// and resume happens at `7s` before rendering finishes, keep `6s` as the pause tail
/// and `7s` as the later resume start. When `0...5s` finishes, callers first render
/// `5...6s`, then restart future segments at `7s`.
private struct SessionSegmentState {
    private(set) var sessionStart: Date?
    private var segmentStart: Date?
    private var pendingSegmentEnd: Date?
    private var pendingPauseEnd: Date?
    private var pendingResumeStart: Date?

    mutating func reset() {
        segmentStart = nil
        pendingSegmentEnd = nil
        pendingPauseEnd = nil
        pendingResumeStart = nil
    }

    mutating func start(at date: Date?) {
        sessionStart = date
        segmentStart = date
    }

    mutating func setSegmentStart(_ date: Date?) {
        segmentStart = date
    }

    mutating func queuePendingPauseIfNeeded(at date: Date) -> Bool {
        guard pendingSegmentEnd != nil else { return false }
        pendingPauseEnd = date
        pendingResumeStart = nil
        return true
    }

    mutating func resumeSession(at date: Date) {
        if pendingPauseEnd != nil {
            pendingResumeStart = date
        } else {
            segmentStart = date
        }
    }

    mutating func nextSegmentIfDue(at date: Date, duration: TimeInterval) -> DateInterval? {
        guard pendingSegmentEnd == nil else { return nil }
        if segmentStart == nil {
            segmentStart = date
        }

        guard let start = segmentStart, date.timeIntervalSince(start) >= duration else { return nil }

        let end = start.addingTimeInterval(duration)
        pendingSegmentEnd = end
        return DateInterval(start: start, end: end)
    }

    mutating func finishPendingSegment(_ end: Date) -> (pauseSegmentEnd: Date?, resumeSegmentStart: Date?) {
        if pendingSegmentEnd == end {
            pendingSegmentEnd = nil
        }

        let pauseSegmentEnd = pendingPauseEnd
        pendingPauseEnd = nil
        let resumeSegmentStart = pendingResumeStart
        pendingResumeStart = nil
        return (pauseSegmentEnd, resumeSegmentStart)
    }

    func segmentStartForPauseSegment(endingAt date: Date, duration: TimeInterval) -> Date {
        let fallbackStart = date.addingTimeInterval(-duration)
        return segmentStart ?? max(sessionStart ?? fallbackStart, fallbackStart)
    }

    mutating func advanceSegmentStart(to end: Date) {
        segmentStart = max(segmentStart ?? end, end)
    }
}

// swiftlint:disable type_body_length
@objcMembers
@_spi(Private) public class SentrySessionReplay: NSObject {
    public private(set) var isFullSession: Bool {
        get { state.withLock { $0.isFullSession } }
        set { state.withLock { $0.isFullSession = newValue } }
    }
    var isSessionPaused: Bool {
        state.withLock { $0.isSessionPaused }
    }
    public private(set) var sessionReplayId: SentryId?

    private var urlToCache: URL?
    /// Weak, because a pending video encoding can release the replay on a background thread, where a
    /// UIView must not be deallocated. The app owns the window this points to.
    private weak var rootView: UIView?
    /// Capture pacing state; main-thread confined and deliberately not guarded by `lock` (see its docs).
    private var lastScreenshotAt: Date?
    /// Capture pacing state; main-thread confined and deliberately not guarded by `lock` (see its docs).
    private var nextScreenshotAt: Date?
    private var imageCollection: [UIImage] = []
    private weak var delegate: SentrySessionReplayDelegate?
    private var replayType = SentryReplayType.buffer

    /// State shared between the main thread and background queues, guarded by `lock`.
    ///
    /// Contains segment bookkeeping (`segmentState`, `currentSegmentId`), capture scheduler state
    /// (`captureSchedulerToken`, `captureSchedulerGeneration`, `nextCaptureActivityCheckAt`) and the
    /// `isFullSession`, `processingScreenshot`, `isSessionPaused` and `reachedMaximumDuration` flags.
    ///
    /// Capture pacing state (`lastScreenshotAt`, `nextScreenshotAt`, `adaptiveScreenshotInterval`,
    /// `deferredScreenshotStart`) is not guarded by this lock; it is main-thread confined and only
    /// mutated from the run-loop capture scheduler callbacks, blocks dispatched to the main
    /// thread, and `start`.
    private struct State {
        var isFullSession = false
        var processingScreenshot = false
        var isSessionPaused = false
        var reachedMaximumDuration = false
        var segmentState = SessionSegmentState()
        var currentSegmentId = 0
        var captureSchedulerToken: NSObject?
        /// Invalidates resume starts queued before a later pause.
        /// Example: reachability resumes off-main, then the app backgrounds before the main-queue
        /// start runs. Without this, the stale start can mark capture as running after pause, so the
        /// next foreground resume may skip restarting the scheduler.
        var captureSchedulerGeneration = 0
        var nextCaptureActivityCheckAt: Date?
    }

    private let state = SentryMutex(State())

    /// Maximum number of trace IDs retained for the current (not-yet-sent) segment, matching
    /// sentry-java's `MAX_CONTEXT_VALUES`. At the cap the oldest ID is evicted so the most recent
    /// registrations, including a buffered replay's triggering trace, are always kept.
    static let maxTraceIds = 100

    /// Trace IDs collected for the current (not-yet-sent) replay segment.
    ///
    /// Written from arbitrary threads: natively while enriching captured events and by hybrid
    /// SDKs through `SentrySDK.internal.replay.registerTraceId(_:)`. Drained when a segment is
    /// captured: in session mode each segment carries the traces registered since the previous one;
    /// a buffer (on-error) flush that emits several segments at once attaches all buffered traces to
    /// the first segment. Either way the replay is searchable by those trace IDs.
    /// Guarded independently of `state` because it is a distinct concern with its own callers.
    private let traceIdBuffer = SentryMutex<[SentryId]>([])

    var privacyOptions = SentryPrivacyOptions()
    private let replayOptions: SentryReplayOptions
    private let replayMaker: SentryReplayVideoMaker
    private let dateProvider: SentryCurrentDateProvider
    private let touchTracker: SentryTouchTracker?
    private let captureScheduler: SentrySessionReplayRunLoopCaptureScheduler
    /// Capture pacing state; main-thread confined and deliberately not guarded by `lock` (see its docs).
    private var adaptiveScreenshotInterval: TimeInterval = 0
    /// Capture pacing state; main-thread confined and deliberately not guarded by `lock` (see its docs).
    private var deferredScreenshotStart: Date?
    public var replayTags: [String: Any]?

    var isRunning: Bool {
        state.withLock {
            $0.captureSchedulerToken != nil
        }
    }

    private var redactOptions: SentryRedactOptions {
        return privacyOptions
    }

    public var screenshotProvider: SentryViewScreenshotProvider
    public var breadcrumbConverter: SentryReplayBreadcrumbConverter

    public init(
        replayOptions: SentryReplayOptions,
        replayFolderPath: URL,
        screenshotProvider: SentryViewScreenshotProvider,
        replayMaker: SentryReplayVideoMaker,
        breadcrumbConverter: SentryReplayBreadcrumbConverter,
        touchTracker: SentryTouchTracker?,
        dateProvider: SentryCurrentDateProvider,
        delegate: SentrySessionReplayDelegate,
        captureScheduler: SentrySessionReplayRunLoopCaptureScheduler
    ) {
        self.replayOptions = replayOptions
        self.dateProvider = dateProvider
        self.delegate = delegate
        self.screenshotProvider = screenshotProvider
        self.urlToCache = replayFolderPath
        self.replayMaker = replayMaker
        self.breadcrumbConverter = breadcrumbConverter
        self.touchTracker = touchTracker
        self.captureScheduler = captureScheduler
    }

    deinit {
        stopCaptureScheduler()
    }

    public func start(rootView: UIView?, fullSession: Bool) {
        SentrySDKLog.debug("[Session Replay] Starting session replay with full session: \(fullSession)")
        guard !isRunning else {
            SentrySDKLog.debug("[Session Replay] Session replay is already running, not starting again")
            return
        }

        self.rootView = rootView
        let now = dateProvider.date()
        resetCapturePacing(at: now)
        startCaptureScheduler()
        state.withLock {
            $0.segmentState.reset()
            $0.currentSegmentId = 0
        }
        sessionReplayId = SentryId()
        imageCollection = []
        replayType = fullSession ? .session : .buffer

        if fullSession {
            startFullReplay(startedAt: lastScreenshotAt)
        }
    }

    private func startFullReplay(startedAt: Date?) {
        SentrySDKLog.debug("[Session Replay] Starting full session replay")
        state.withLock {
            $0.segmentState.start(at: startedAt)
            $0.isFullSession = true
        }
        guard let sessionReplayId = sessionReplayId else { return }
        delegate?.sessionReplayStarted(replayId: sessionReplayId)
    }

    public func pauseSessionMode() {
        SentrySDKLog.debug("[Session Replay] Pausing session mode")
        let pauseDate = dateProvider.date()
        state.withLock {
            $0.isSessionPaused = true

            if !queuePendingPauseSegmentIfNeeded(state: &$0, at: pauseDate) {
                $0.segmentState.setSegmentStart(nil)
            }
        }
    }

    public func pause() {
        SentrySDKLog.debug("[Session Replay] Pausing session")
        stopCaptureScheduler()
        touchTracker?.disable()

        let pauseDate = dateProvider.date()
        let shouldPreparePauseSegment = state.withLock { (state: inout State) -> Bool in
            guard state.isFullSession else { return false }
            guard !queuePendingPauseSegmentIfNeeded(state: &state, at: pauseDate) else { return false }
            return true
        }

        if shouldPreparePauseSegment {
            prepareSegmentUntil(date: pauseDate)
        }
    }

    private func queuePendingPauseSegmentIfNeeded(state: inout State, at pauseDate: Date) -> Bool {
        guard state.isFullSession else { return false }
        return state.segmentState.queuePendingPauseIfNeeded(at: pauseDate)
    }

    public func resume() {
        SentrySDKLog.debug("[Session Replay] Resuming session")
        let resumeDate = dateProvider.date()
        let schedulerGeneration = state.withLock { (state: inout State) -> Int? in
            if state.isFullSession && state.isSessionPaused {
                return nil
            }

            guard !state.reachedMaximumDuration else {
                SentrySDKLog.warning("[Session Replay] Reached maximum duration, not resuming")
                return nil
            }
            guard state.captureSchedulerToken == nil else {
                SentrySDKLog.debug("[Session Replay] Session is already running, not resuming")
                return nil
            }

            state.captureSchedulerGeneration += 1
            if state.isFullSession {
                state.segmentState.resumeSession(at: resumeDate)
            } else {
                state.segmentState.setSegmentStart(nil)
            }
            return state.captureSchedulerGeneration
        }
        guard let schedulerGeneration = schedulerGeneration else { return }

        runOnMainThread { [weak self] in
            guard let self = self else { return }

            if self.startCaptureScheduler(expectedGeneration: schedulerGeneration) {
                self.touchTracker?.enable()
                self.resetCapturePacing(at: self.dateProvider.date())
            }
        }
    }

    func resumeSessionMode(restartCaptureScheduler: Bool = true) {
        SentrySDKLog.debug("[Session Replay] Resuming session mode")
        let resumeDate = dateProvider.date()
        state.withLock {
            $0.isSessionPaused = false
            if $0.isFullSession {
                $0.segmentState.resumeSession(at: resumeDate)
            }
        }
        guard restartCaptureScheduler else { return }
        resume()
    }

    /// Registers a trace ID with the current replay segment.
    ///
    /// This is the single path shared by native auto-collection and the hybrid
    /// `SentrySDK.internal.replay.registerTraceId(_:)` API. `SentryId.empty` is ignored, matching
    /// sentry-java. Duplicate IDs are ignored; at most ``maxTraceIds`` are kept, evicting the oldest
    /// so the most recent traces survive the cap. Safe to call from any thread.
    func registerTraceId(_ traceId: SentryId) {
        guard traceId != SentryId.empty else {
            SentrySDKLog.debug("[Session Replay] Ignoring empty trace ID")
            return
        }
        traceIdBuffer.withLock { buffer in
            guard !buffer.contains(where: { $0 == traceId }) else { return }
            // A buffer (on-error) replay accumulates trace IDs for the whole recording and only
            // drains on flush, so at the cap we must evict the *oldest* rather than drop the new
            // one: the triggering event's trace arrives last, and it is the ID used to find the
            // replay. Keeping the most recent ``maxTraceIds`` guarantees that trace survives.
            if buffer.count >= SentrySessionReplay.maxTraceIds {
                let evicted = buffer.removeFirst()
                SentrySDKLog.debug("[Session Replay] Reached maximum trace IDs for segment, evicting oldest: \(evicted.sentryIdString)")
            }
            buffer.append(traceId)
        }
    }

#if DEBUG // Test support.
    /// The trace IDs currently buffered for the not-yet-sent segment, as hex strings.
    func getCollectedTraceIdsTestOnly() -> [String] {
        traceIdBuffer.withLock { $0.map { $0.sentryIdString } }
    }
#endif

    public func captureReplayFor(event: Event) {
        SentrySDKLog.debug("[Session Replay] Capturing replay for event: \(event)")
        guard isRunning else {
            SentrySDKLog.debug("[Session Replay] Session replay is not running, not capturing replay")
            return
        }

        if isFullSession {
            SentrySDKLog.info("[Session Replay] Session replay is in full session mode, setting event context")
            setEventContext(event: event)
            return
        }

        guard (event.error != nil || event.exceptions?.isEmpty == false) && captureReplay() else {
            SentrySDKLog.debug("[Session Replay] Not capturing replay, reason: event is not an error or exceptions are empty")
            return
        }

        setEventContext(event: event)
    }

    @discardableResult
    public func captureReplay() -> Bool {
        guard isRunning else {
            SentrySDKLog.debug("[Session Replay] Session replay is not running, not capturing replay")
            return false
        }
        guard !isFullSession else {
            SentrySDKLog.debug("[Session Replay] Session replay is full, not capturing replay")
            return true
        }

        guard delegate?.sessionReplayShouldCaptureReplayForError() == true else {
            SentrySDKLog.debug("[Session Replay] Not capturing replay, reason: delegate should not capture replay")
            return false
        }

        captureReplayInternal(replayType: .buffer)
        return true
    }

    @nonobjc func captureForFeedback() -> SentryId? {
        // Serialize form and manual API triggers with the main-thread capture lifecycle.
        runOnMainThreadSync {
            guard isRunning else { return nil }
            if isFullSession {
                flush()
            } else if !captureReplay() {
                return nil
            }
            return sessionReplayId
        }
    }

    func flush() {
        if isFullSession {
            guard isRunning else { return }
            pause()
            resume()
            return
        }

        captureReplayInternal(replayType: .session)
    }

    private func captureReplayInternal(replayType: SentryReplayType) {
        // `lastScreenshotAt` is main-thread confined with the capture pacing state.
        let startedAt = runOnMainThreadSync { lastScreenshotAt }
        self.replayType = replayType
        startFullReplay(startedAt: startedAt)
        let replayStart = dateProvider.date().addingTimeInterval(-replayOptions.errorReplayDuration - (Double(replayOptions.frameRate) / 2.0))

        createAndCaptureInBackground(startedAt: replayStart, endedAt: dateProvider.date(), replayType: replayType)
    }

    private func setEventContext(event: Event) {
        SentrySDKLog.debug("[Session Replay] Setting event context")
        guard let sessionReplayId = sessionReplayId, event.type != "replay_video" else {
            SentrySDKLog.debug("[Session Replay] Not setting event context, reason: session replay id is nil or event type is replay_video")
            return
        }

        var context = event.context ?? [:]
        context["replay"] = ["replay_id": sessionReplayId.sentryIdString]
        event.context = context

        var tags = ["replayId": sessionReplayId.sentryIdString]
        if let eventTags = event.tags {
            tags.merge(eventTags) { (_, new) in new }
        }
        event.tags = tags
    }

    /// Decides on each run-loop pass whether to capture a screenshot. Stages, in order:
    /// 1. Skip captures while session mode is paused or once the maximum duration is reached.
    /// 2. Skip while a previous screenshot is still being processed.
    /// 3. Throttle view-hierarchy activity checks via `shouldCheckCaptureActivity`.
    /// 4. Apply pacing: interaction captures use the base frame interval, idle captures the
    ///    adaptive backoff interval.
    /// 5. Defer captures during interactions and while animations are running (up to a maximum
    ///    deferral each), then capture.
    ///
    /// Early exits after stage 1 still call `prepareFullSessionSegmentsIfNeeded` so session
    /// segments are cut on time even when no screenshot is taken.
    // swiftlint:disable function_body_length cyclomatic_complexity
    private func captureFrameIfNeeded(isInteractiveRunLoopMode: Bool = false) {
        guard isRunning else { return }

        let now = dateProvider.date()
        let fullSessionState = state.withLock { (isFullSession: $0.isFullSession, sessionStart: $0.segmentState.sessionStart) }

        if fullSessionState.isFullSession && state.withLock({ $0.isSessionPaused }) {
            return
        }

        if let sessionStart = fullSessionState.sessionStart,
            fullSessionState.isFullSession,
            now.timeIntervalSince(sessionStart) > replayOptions.maximumDuration {
            SentrySDKLog.debug("[Session Replay] Reached maximum duration, pausing session")
            state.withLock { $0.reachedMaximumDuration = true }
            pause()
            delegate?.sessionReplayEnded()
            return
        }

        guard !state.withLock({ $0.processingScreenshot }) else {
            prepareFullSessionSegmentsIfNeeded(until: now)
            return
        }

        guard shouldCheckCaptureActivity(at: now, isInteractiveRunLoopMode: isInteractiveRunLoopMode) else {
            prepareFullSessionSegmentsIfNeeded(until: now)
            return
        }

        let captureActivityReason = isInteractiveRunLoopMode
            ? .interaction
            : rootView.flatMap { SentrySessionReplayCaptureGuard.captureActivityReason(rootView: $0, options: redactOptions) }
        let isInteractionCapture = captureActivityReason == .interaction

        guard shouldCaptureScreenshot(at: now, usesAdaptiveBackoff: !isInteractionCapture) else {
            let activityCheckInterval: TimeInterval
            if let nextScreenshotAt = nextScreenshotAt {
                activityCheckInterval = max(0, min(baseScreenshotInterval, nextScreenshotAt.timeIntervalSince(now)))
            } else {
                activityCheckInterval = baseScreenshotInterval
            }
            state.withLock { $0.nextCaptureActivityCheckAt = now.addingTimeInterval(activityCheckInterval) }
            prepareFullSessionSegmentsIfNeeded(until: now)
            return
        }

        let deferralDecision = screenshotDeferralDecision(activityReason: captureActivityReason, at: now)
        if deferralDecision == .defer {
            scheduleNextScreenshot(after: CapturePacing.captureDeferralInterval, from: now)
            prepareFullSessionSegmentsIfNeeded(until: now)
            return
        }

        guard takeScreenshot(timestamp: now, completion: { [weak self] metadata in
            guard let self = self else { return }
            self.runOnMainThread { [weak self] in
                guard let self = self else { return }
                defer { self.state.withLock { $0.processingScreenshot = false } }

                if !isInteractionCapture {
                    if deferralDecision == .captureAfterDeferral {
                        self.adaptiveScreenshotInterval = 0
                    } else {
                        self.updateAdaptiveScreenshotInterval(metadata.mainThreadDuration)
                    }
                }

                let finishedAt = self.dateProvider.date()
                self.lastScreenshotAt = finishedAt
                self.scheduleNextScreenshot(after: self.screenshotInterval(usesAdaptiveBackoff: !isInteractionCapture), from: finishedAt)

                let shouldPrepareSegment = self.state.withLock { state in
                    state.captureSchedulerToken != nil && !state.isSessionPaused && !state.reachedMaximumDuration
                }
                if shouldPrepareSegment {
                    self.prepareFullSessionSegmentsIfNeeded(until: finishedAt)
                }
            }
        }) else {
            let finishedAt = dateProvider.date()
            lastScreenshotAt = finishedAt
            scheduleNextScreenshot(after: screenshotInterval(usesAdaptiveBackoff: !isInteractionCapture), from: finishedAt)
            prepareFullSessionSegmentsIfNeeded(until: finishedAt)
            return
        }
    }
    // swiftlint:enable function_body_length cyclomatic_complexity

    private var baseScreenshotInterval: TimeInterval {
        1.0 / Double(replayOptions.frameRate)
    }

    private func resetCapturePacing(at date: Date) {
        lastScreenshotAt = date
        adaptiveScreenshotInterval = 0
        deferredScreenshotStart = nil
        scheduleNextScreenshot(after: screenshotInterval(), from: date)
    }

    private func screenshotInterval(usesAdaptiveBackoff: Bool = true) -> TimeInterval {
        usesAdaptiveBackoff ? max(baseScreenshotInterval, adaptiveScreenshotInterval) : baseScreenshotInterval
    }

    private func shouldCaptureScreenshot(at date: Date, usesAdaptiveBackoff: Bool = true) -> Bool {
        if !usesAdaptiveBackoff, let lastScreenshotAt = lastScreenshotAt {
            return isDeadlineReached(lastScreenshotAt.addingTimeInterval(baseScreenshotInterval), at: date)
        }

        guard let nextScreenshotAt = nextScreenshotAt else { return true }
        return isDeadlineReached(nextScreenshotAt, at: date)
    }

    /// Whether `date` is at or past `deadline`, within ``CapturePacing/screenshotIntervalTolerance``
    /// to absorb run-loop scheduling jitter.
    private func isDeadlineReached(_ deadline: Date, at date: Date) -> Bool {
        date.timeIntervalSince(deadline) >= -CapturePacing.screenshotIntervalTolerance
    }

    private func scheduleNextScreenshot(after interval: TimeInterval, from date: Date) {
        nextScreenshotAt = date.addingTimeInterval(interval)
        state.withLock { state in
            state.nextCaptureActivityCheckAt = date.addingTimeInterval(min(interval, baseScreenshotInterval))
        }
    }

    private func shouldCheckCaptureActivity(at date: Date, isInteractiveRunLoopMode: Bool) -> Bool {
        if isInteractiveRunLoopMode {
            return shouldCaptureScreenshot(at: date, usesAdaptiveBackoff: false)
        }

        if shouldCaptureScreenshot(at: date) {
            return true
        }

        let nextCaptureActivityCheckAt: Date? = state.withLock { state in
            state.nextCaptureActivityCheckAt
        }
        guard let nextCaptureActivityCheckAt = nextCaptureActivityCheckAt else { return true }
        return isDeadlineReached(nextCaptureActivityCheckAt, at: date)
    }

    @discardableResult
    private func startCaptureScheduler(expectedGeneration: Int? = nil) -> Bool {
        let token = NSObject()
        let shouldInstallObserver = state.withLock { state in
            if let expectedGeneration, state.captureSchedulerGeneration != expectedGeneration {
                return false
            }
            guard state.captureSchedulerToken == nil else { return false }

            if expectedGeneration == nil {
                state.captureSchedulerGeneration += 1
            }
            state.captureSchedulerToken = token
            return true
        }
        guard shouldInstallObserver else { return false }

        captureScheduler.start(token: token) { [weak self] isInteractiveRunLoopMode in
            self?.captureFrameIfNeeded(isInteractiveRunLoopMode: isInteractiveRunLoopMode)
        }
        return true
    }

    private func stopCaptureScheduler() {
        let token = state.withLock { (state: inout State) -> NSObject? in
            state.captureSchedulerGeneration += 1
            let token = state.captureSchedulerToken
            state.captureSchedulerToken = nil
            state.nextCaptureActivityCheckAt = nil
            return token
        }

        guard let token = token else { return }
        captureScheduler.stop(token: token)
    }

    /// Tuning constants for the screenshot capture pacing and adaptive backoff policy.
    private enum CapturePacing {
        /// Interval to wait before re-evaluating a capture that was deferred due to ongoing
        /// interactions or animations.
        static let captureDeferralInterval: TimeInterval = 0.25
        /// Captures taking at least this long double the adaptive screenshot interval;
        /// faster captures halve it again.
        ///
        /// The threshold applies to main-thread capture cost only (redaction + render).
        /// Real masked screens commonly spend 60-90 ms there, so 50 ms latched the interval
        /// at the 5 s maximum and produced single-frame segments.
        static let slowCaptureThreshold: TimeInterval = 0.15
        /// Upper bound for the adaptive screenshot interval.
        /// Kept well below the default session segment duration so a backed-off session still
        /// captures multiple frames per segment.
        static let maximumAdaptiveCaptureInterval: TimeInterval = 2
        /// Maximum time captures can be deferred due to animations before forcing a capture.
        static let maximumAnimationCaptureDeferralInterval: TimeInterval = 1
        /// Maximum time captures can be deferred due to interactions before forcing a capture.
        ///
        /// A capture blocks the main thread for longer than a frame, which is most noticeable while
        /// content follows the user's finger. Kept below the default session segment duration so a
        /// long scroll still captures at least one frame per segment.
        static let maximumInteractionCaptureDeferralInterval: TimeInterval = 3
        /// Tolerance applied when comparing dates against capture deadlines, to absorb
        /// run-loop scheduling jitter.
        static let screenshotIntervalTolerance: TimeInterval = 0.001
    }

    private enum ScreenshotDeferralDecision {
        case none
        case `defer`
        case captureAfterDeferral
    }

    private func screenshotDeferralDecision(
        activityReason: SentrySessionReplayCaptureGuard.CaptureActivityReason?,
        at date: Date
    ) -> ScreenshotDeferralDecision {
        let maximumDeferralInterval: TimeInterval
        switch activityReason {
        case .interaction:
            maximumDeferralInterval = CapturePacing.maximumInteractionCaptureDeferralInterval
        case .animation:
            maximumDeferralInterval = CapturePacing.maximumAnimationCaptureDeferralInterval
        case nil:
            deferredScreenshotStart = nil
            return .none
        }

        guard let deferredScreenshotStart = deferredScreenshotStart else {
            self.deferredScreenshotStart = date
            return .defer
        }

        let deferralDuration = date.timeIntervalSince(deferredScreenshotStart)
        guard deferralDuration >= maximumDeferralInterval else {
            return .defer
        }

        SentrySDKLog.debug("[Session Replay] Forcing screenshot after deferring for \(deferralDuration)s")
        self.deferredScreenshotStart = nil
        return .captureAfterDeferral
    }

    private func updateAdaptiveScreenshotInterval(_ captureDuration: TimeInterval) {
        guard captureDuration > 0 else { return }

        guard captureDuration >= CapturePacing.slowCaptureThreshold else {
            guard adaptiveScreenshotInterval > 0 else { return }

            let nextInterval = adaptiveScreenshotInterval / 2
            adaptiveScreenshotInterval = nextInterval <= baseScreenshotInterval ? 0 : nextInterval
            return
        }

        let nextInterval = adaptiveScreenshotInterval > 0 ? adaptiveScreenshotInterval * 2 : baseScreenshotInterval * 2
        adaptiveScreenshotInterval = min(nextInterval, CapturePacing.maximumAdaptiveCaptureInterval)
        SentrySDKLog.debug("[Session Replay] Screenshot capture took \(captureDuration)s, backing off to \(adaptiveScreenshotInterval)s")
    }

    // swiftlint:disable:next cyclomatic_complexity
    private func prepareFullSessionSegmentsIfNeeded(until date: Date) {
        let sessionSegmentDuration = replayOptions.sessionSegmentDuration
        guard sessionSegmentDuration > 0 else {
            SentrySDKLog.debug("[Session Replay] Not preparing segment, reason: session segment duration is not positive")
            return
        }

        let segmentBounds: DateInterval? = state.withLock { state in
            guard state.isFullSession else { return nil }
            return state.segmentState.nextSegmentIfDue(at: date, duration: sessionSegmentDuration)
        }
        guard let segmentBounds = segmentBounds else { return }
        let segmentEnd = segmentBounds.end

        if !prepareSegment(from: segmentBounds.start, until: segmentEnd, completion: { [weak self] in
            self?.finishPendingSegment(segmentEnd)
        }) {
            finishPendingSegment(segmentEnd)
        }
    }

    private func finishPendingSegment(_ segmentEnd: Date) {
        let pending = state.withLock { state in
            state.segmentState.finishPendingSegment(segmentEnd)
        }

        if let pauseSegmentEnd = pending.pauseSegmentEnd {
            prepareSegmentUntil(date: pauseSegmentEnd)
        }

        if let resumeSegmentStart = pending.resumeSegmentStart {
            state.withLock { state in
                state.segmentState.setSegmentStart(resumeSegmentStart)
            }
        }
    }

    private func prepareSegmentUntil(date: Date) {
        let segmentStart = state.withLock { state in
            state.segmentState.segmentStartForPauseSegment(endingAt: date, duration: replayOptions.sessionSegmentDuration)
        }
        prepareSegment(from: segmentStart, until: date)
    }

    @discardableResult
    private func prepareSegment(
        from segmentStart: Date,
        until date: Date,
        completion: (() -> Void)? = nil
    ) -> Bool {
        SentrySDKLog.debug("[Session Replay] Preparing segment until date: \(date)")
        guard date > segmentStart else {
            SentrySDKLog.debug("[Session Replay] Not preparing segment, reason: segment duration is empty")
            return false
        }

        guard let pathToSegment = urlToCache?.appendingPathComponent("segments") else {
            SentrySDKLog.debug("[Session Replay] Not preparing segment, reason: could not create path to segments folder")
            return false
        }

        let fileManager = FileManager.default
        if !fileManager.fileExists(atPath: pathToSegment.path) {
            do {
                try fileManager.createDirectory(atPath: pathToSegment.path, withIntermediateDirectories: true, attributes: nil)
                SentrySDKLog.debug("[Session Replay] Created segments folder at path: \(pathToSegment.path)")
            } catch {
                SentrySDKLog.debug("Can't create session replay segment folder. Error: \(error.localizedDescription)")
                return false
            }
        }

        createAndCaptureInBackground(
            startedAt: segmentStart,
            endedAt: date,
            replayType: replayType,
            completion: completion
        )
        return true
    }

    private func createAndCaptureInBackground(
        startedAt: Date,
        endedAt: Date,
        replayType: SentryReplayType,
        completion: (() -> Void)? = nil
    ) {
        SentrySDKLog.debug("[Session Replay] Creating replay video started at date: \(startedAt), replayType: \(replayType)")
        // Creating a video is computationally expensive, therefore perform it on a background queue.
        // Capture self strongly so a pending segment (e.g. from flush) is still sent when the replay
        // is stopped and released before encoding finishes. The closure is released after it runs.
        self.replayMaker.createVideoInBackgroundWith(beginning: startedAt, end: endedAt) { videos in
            SentrySDKLog.debug("[Session Replay] Created replay video with \(videos.count) segments")
            for video in videos {
                self.processNewlyAvailableSegment(videoInfo: video, replayType: replayType)
            }
            completion?()
            SentrySDKLog.debug("[Session Replay] Finished processing replay video with \(videos.count) segments")
        }
    }

    private func processNewlyAvailableSegment(videoInfo: SentryVideoInfo, replayType: SentryReplayType) {
        SentrySDKLog.debug("[Session Replay] Processing new segment available for replayType: \(replayType), videoInfo: \(videoInfo)")
        guard let sessionReplayId = sessionReplayId else {
            SentrySDKLog.warning("[Session Replay] No session replay ID available, ignoring segment.")
            return
        }
        let segmentId = state.withLock { (state: inout State) -> Int in
            let segmentId = state.currentSegmentId
            state.currentSegmentId += 1
            return segmentId
        }

        captureSegment(segment: segmentId, video: videoInfo, replayId: sessionReplayId, replayType: replayType)
        replayMaker.releaseFramesUntil(videoInfo.end)
        state.withLock { state in
            // Advance the segment start monotonically; never move it backwards.
            state.segmentState.advanceSegmentStart(to: videoInfo.end)
        }
        SentrySDKLog.debug("[Session Replay] Processed segment, incrementing currentSegmentId to: \(segmentId + 1)")
    }

    private func captureSegment(segment: Int, video: SentryVideoInfo, replayId: SentryId, replayType: SentryReplayType) {
        SentrySDKLog.debug("[Session Replay] Capturing segment: \(segment), replayId: \(replayId), replayType: \(replayType)")
        let replayEvent = SentryReplayEvent(eventId: replayId, replayStartTimestamp: video.start, replayType: replayType, segmentId: segment)

        replayEvent.sdk = self.replayOptions.sdkInfo
        replayEvent.timestamp = video.end
        replayEvent.urls = video.screens

        // Drain the per-segment trace-id buffer so each segment reports only the traces seen
        // during its window. Left nil (omitted from the payload) when no traces were collected.
        let traceIds = traceIdBuffer.withLock { buffer -> [SentryId] in
            let collected = buffer
            buffer.removeAll()
            return collected
        }
        if !traceIds.isEmpty {
            replayEvent.traceIds = traceIds
        }

        let breadcrumbs = delegate?.breadcrumbsForSessionReplay() ?? []

        var events = breadcrumbConverter.convert(breadcrumbs, from: video.start, until: video.end)
        if let touchTracker = touchTracker {
            SentrySDKLog.debug("[Session Replay] Adding touch tracker events")
            events.append(contentsOf: touchTracker.replayEvents(from: video.start, until: video.end))
            touchTracker.flushFinishedEvents()
        }

        if segment == 0 {
            SentrySDKLog.debug("[Session Replay] Adding options event to segment 0")
            if let customOptions = replayTags {
                events.append(SentryRRWebOptionsEvent(timestamp: video.start, customOptions: customOptions))
            } else {
                events.append(SentryRRWebOptionsEvent(timestamp: video.start, options: self.replayOptions, redactOptions: self.redactOptions))
            }
        }

        let recording = SentryReplayRecording(segmentId: segment, video: video, extraEvents: events)

        delegate?.sessionReplayNewSegment(replayEvent: replayEvent, replayRecording: recording, videoUrl: video.path)

        do {
            try FileManager.default.removeItem(at: video.path)
            SentrySDKLog.debug("[Session Replay] Deleted replay segment from disk")
        } catch {
            SentrySDKLog.debug("[Session Replay] Could not delete replay segment from disk: \(error)")
        }
    }

    private func takeScreenshot(timestamp: Date, completion: @escaping (SentryViewPhotographerScreenshotMetadata) -> Void) -> Bool {
        guard let rootView = rootView else {
            SentrySDKLog.debug("[Session Replay] Not taking screenshot, reason: root view is nil")
            return false
        }
        SentrySDKLog.debug("[Session Replay] Taking screenshot of root view: \(rootView)")

        let canProceed = state.withLock { (state: inout State) -> Bool in
            guard !state.processingScreenshot else {
                SentrySDKLog.debug("[Session Replay] Not taking screenshot, reason: processing screenshot")
                return false
            }
            state.processingScreenshot = true
            return true
        }
        guard canProceed else { return false }

        SentrySDKLog.debug("[Session Replay] Getting screenshot from screenshot provider")
        let screenName = delegate?.currentScreenNameForSessionReplay()

        let handleScreenshot: (UIImage, SentryViewPhotographerScreenshotMetadata) -> Void = { [weak self] screenshot, metadata in
            guard let self = self else { return }

            SentrySDKLog.debug("[Session Replay] New frame available, for screen: \(screenName ?? "nil")")
            self.state.withLock { _ in
                self.replayMaker.addFrameAsync(timestamp: timestamp, maskedViewImage: screenshot, forScreen: screenName)
            }
            completion(metadata)
        }

        if let timedScreenshotProvider = screenshotProvider as? SentryTimedViewScreenshotProvider {
            timedScreenshotProvider.timedImage(view: rootView) { screenshot, metadata in
                handleScreenshot(screenshot, metadata)
            }
        } else {
            let captureStart = dateProvider.systemTime()
            screenshotProvider.image(view: rootView) { [dateProvider] screenshot in
                let captureEnd = dateProvider.systemTime()
                let captureDuration = captureEnd >= captureStart
                    ? TimeInterval(captureEnd - captureStart) / TimeInterval(NSEC_PER_SEC)
                    : 0
                handleScreenshot(screenshot, SentryViewPhotographerScreenshotMetadata(
                    redactDuration: captureDuration,
                    renderDuration: 0,
                    maskDuration: 0
                ))
            }
        }
        return true
    }

    private func runOnMainThread(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }

    private func runOnMainThreadSync<T>(_ block: () -> T) -> T {
        if Thread.isMainThread {
            return block()
        } else {
            return DispatchQueue.main.sync(execute: block)
        }
    }
}
// swiftlint:enable type_body_length

#endif
// swiftlint:enable file_length missing_docs
