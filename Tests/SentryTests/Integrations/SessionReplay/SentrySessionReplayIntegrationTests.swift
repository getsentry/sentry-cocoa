@_spi(Private) import SentryTestUtils
#if canImport(UIKit)
import UIKit
#endif
@_spi(Private) @testable import Sentry
import _SentryPrivate
// swiftlint:disable file_length
import Foundation
import XCTest

#if os(iOS) || os(tvOS)

class SentrySessionReplayIntegrationTests: XCTestCase {

    private var uiApplication: TestSentryUIApplication!
    private var globalEventProcessor: SentryGlobalEventProcessor!
    private var dateProvider: TestCurrentDateProvider!
    private var captureScheduler: DefaultSentrySessionReplayRunLoopCaptureScheduler<TestSessionReplayRunLoopObserver>!
    private var createdObservationBlock: ((TestSessionReplayRunLoopObserver?, CFRunLoopActivity) -> Void)?
    private var observationBlock: ((TestSessionReplayRunLoopObserver?, CFRunLoopActivity) -> Void)?
    private let testObserver = TestSessionReplayRunLoopObserver()
    private let currentRunLoopMode = RunLoop.Mode.default

    private struct TestSessionReplayRunLoopObserver: SentryRunLoopObserver { }
    
    override func setUpWithError() throws {
        guard #available(iOS 16.0, tvOS 16.0, *) else {
            throw XCTSkip("iOS version not supported")
        }

        #if targetEnvironment(macCatalyst)
        if #available(macCatalyst 26.0, *) {
            throw XCTSkip(
                "Creating UIWindow in an unhosted Mac Catalyst test throws "
                    + "NSInternalInconsistencyException on macOS 26 and later."
            )
        }
        #endif

        uiApplication = TestSentryUIApplication()
        globalEventProcessor = SentryGlobalEventProcessor()
        uiApplication.windows = [UIWindow()]
        dateProvider = TestCurrentDateProvider()
        captureScheduler = DefaultSentrySessionReplayRunLoopCaptureScheduler<TestSessionReplayRunLoopObserver>(
            createObserver: { [unowned self] _, _, _, _, block in
                self.createdObservationBlock = block
                return self.testObserver
            },
            addObserver: { [unowned self] _, _, _ in self.observationBlock = self.createdObservationBlock },
            removeObserver: { [unowned self] _, _, _ in self.observationBlock = nil },
            currentRunLoopMode: { [unowned self] in self.currentRunLoopMode }
        )

        SentryDependencyContainer.sharedInstance().applicationOverride = uiApplication
        SentryDependencyContainer.sharedInstance().reachability = TestSentryReachability()
        SentryDependencyContainer.sharedInstance().globalEventProcessor = globalEventProcessor
        SentryDependencyContainer.sharedInstance().dateProvider = dateProvider
        SentryDependencyContainer.sharedInstance().sessionReplayCaptureScheduler = captureScheduler
    }
    
    override func tearDown() {
        // Crash recovery encodes on the replay processing queue and only deletes the
        // session folder and `replay.last` after the recovered replay was captured. Tests
        // return as soon as the capture fulfills their expectation, so without this wait
        // the leftover work races the next test, which writes the same replay folder.
        XCTAssertTrue(
            SentryDependencyContainer.sharedInstance().replayRecoveryIdleGate.waitForIdle(timeout: 10),
            "Replay crash recovery did not finish before tearDown"
        )
        super.tearDown()
        // swiftlint:disable:next avoid_clear_test_state - just disabled to allow adding the SwiftLint rule. Please double check if you can remove this when touching this.
        clearTestState()
    }
    
    private func getSut() throws -> SentrySessionReplayIntegration {
        return try XCTUnwrap(sessionReplayIntegration())
    }

    private func sessionReplayIntegration() -> SentrySessionReplayIntegration? {
        return SentrySDKInternal.currentHub().installedIntegrations()
            .first { $0 is SentrySessionReplayIntegration } as? SentrySessionReplayIntegration
    }

    private func waitForReplayCommand() {
        let commandExpectation = expectation(description: "Replay command executed")
        DispatchQueue.main.async { commandExpectation.fulfill() }
        wait(for: [commandExpectation], timeout: 1)
    }
    
    private func startSDK(sessionSampleRate: Float, errorSampleRate: Float, enableSwizzling: Bool = true, noIntegrations: Bool = false, configure: ((Options) -> Void)? = nil) {
        SentrySDK.start {
            $0.dsn = "https://user@test.com/test"
            $0.removeAllIntegrations()
            if !noIntegrations {
                $0.sessionReplay = SentryReplayOptions(sessionSampleRate: sessionSampleRate, onErrorSampleRate: errorSampleRate)
            }
            $0.enableSwizzling = enableSwizzling
            $0.cacheDirectoryPath = FileManager.default.temporaryDirectory.path
            configure?($0)
        }
        SentrySDKInternal.currentHub().startSession()
    }
    
    func testInstallWithZeroSampleRates_shouldRemainIdle() throws {
        startSDK(sessionSampleRate: 0, errorSampleRate: 0)

        let sut = try getSut()
        XCTAssertEqual(SentrySDKInternal.currentHub().trimmedInstalledIntegrationNames().count, 2) // Metrics and SessionReplay
        XCTAssertEqual(globalEventProcessor.acceptedEventHandlers.count, 1)
        XCTAssertNil(sut.sessionReplay)
        XCTAssertFalse(try XCTUnwrap(sut.getTouchTracker()).isEnabled)
    }

    func testAcceptedEventHandler_whenEventHasTraceContext_shouldRegisterTraceIdOnRecordingReplay() throws {
        // -- Arrange --
        startSDK(sessionSampleRate: 0, errorSampleRate: 1)
        let replay = try XCTUnwrap(getSut().sessionReplay)
        let traceId = SentryId().sentryIdString

        let event = Event()
        event.context = ["trace": ["trace_id": traceId]]

        // -- Act --
        // Run the event through the real accepted event handlers, which include the Session Replay
        // integration's handler that extracts the trace id (#7964).
        globalEventProcessor.reportAccepted(event)

        // -- Assert --
        XCTAssertEqual(replay.getCollectedTraceIdsTestOnly(), [traceId])
    }

    func testAcceptedEventHandler_whenReplayVideoEvent_shouldNotRegisterTraceId() throws {
        // -- Arrange --
        startSDK(sessionSampleRate: 0, errorSampleRate: 1)
        let replay = try XCTUnwrap(getSut().sessionReplay)

        let event = Event()
        event.type = SentryEnvelopeItemTypes.replayVideo
        event.context = ["trace": ["trace_id": SentryId().sentryIdString]]

        // -- Act --
        globalEventProcessor.reportAccepted(event)

        // -- Assert --
        // A replay_video event carries no trace of its own, so it must not associate a trace id.
        XCTAssertTrue(replay.getCollectedTraceIdsTestOnly().isEmpty)
    }

    func testAcceptedEventHandler_whenEventHasNoTraceContext_shouldNotRegisterTraceId() throws {
        // -- Arrange --
        startSDK(sessionSampleRate: 0, errorSampleRate: 1)
        let replay = try XCTUnwrap(getSut().sessionReplay)

        let event = Event()

        // -- Act --
        globalEventProcessor.reportAccepted(event)

        // -- Assert --
        XCTAssertTrue(replay.getCollectedTraceIdsTestOnly().isEmpty)
    }

    func testAcceptedEventHandler_whenTransaction_shouldRegisterTransactionsOwnTraceId() throws {
        // -- Arrange --
        startSDK(sessionSampleRate: 0, errorSampleRate: 1)
        let replay = try XCTUnwrap(getSut().sessionReplay)

        // By the time global processors run the tracer has been removed from the scope, so a
        // transaction's `context["trace"]` holds the idle propagation trace, not the transaction's
        // own. The integration must read the transaction's own trace instead (#7964).
        let tracer = SentryTracer(context: SpanContext(operation: "test"), framesTracker: nil)
        let transaction = Transaction(trace: tracer, children: [])
        transaction.context = ["trace": ["trace_id": SentryId().sentryIdString]]

        // -- Act --
        globalEventProcessor.reportAccepted(transaction)

        // -- Assert --
        XCTAssertEqual(replay.getCollectedTraceIdsTestOnly(), [tracer.traceId.sentryIdString])
    }

    func testAcceptedEventHandler_whenFatalEvent_shouldNotRegisterTraceIdOnCurrentReplay() throws {
        // -- Arrange --
        startSDK(sessionSampleRate: 1, errorSampleRate: 1)
        let replay = try XCTUnwrap(getSut().sessionReplay)

        let crash = Event(error: NSError(domain: "Error", code: 1))
        crash.context = ["trace": ["trace_id": SentryId().sentryIdString]]
        crash.isFatalEvent = true

        // -- Act --
        globalEventProcessor.reportAccepted(crash)

        // -- Assert --
        // A crash belongs to the previous session, recovered and sent separately, so its trace
        // must not be attached to the current session's replay segment.
        XCTAssertTrue(replay.getCollectedTraceIdsTestOnly().isEmpty)
    }

    func testAcceptedEventHandler_whenEventFromPreviousProcess_shouldNotAssociateCurrentReplay() throws {
        // -- Arrange --
        startSDK(sessionSampleRate: 1, errorSampleRate: 1)
        let replay = try XCTUnwrap(getSut().sessionReplay)

        let event = Event(error: NSError(domain: "Error", code: 1))
        event.context = ["trace": ["trace_id": SentryId().sentryIdString]]
        event.isFromPreviousProcess = true

        // -- Act --
        globalEventProcessor.reportAccepted(event)

        // -- Assert --
        // The event describes a previous process, such as a MetricKit diagnostic delivered on a later
        // launch, which the current replay didn't record.
        XCTAssertTrue(replay.getCollectedTraceIdsTestOnly().isEmpty)
        XCTAssertNil(event.context?["replay"])
    }

    func testCaptureError_whenBufferingAndDroppedByBeforeSend_shouldNotCaptureReplay() throws {
        // -- Arrange --
        startSDK(sessionSampleRate: 0, errorSampleRate: 1) { options in
            options.beforeSend = { _, _ in nil }
        }
        let replay = try XCTUnwrap(getSut().sessionReplay)

        // -- Act --
        SentrySDK.capture(error: NSError(domain: "Error", code: 1))

        // -- Assert --
        XCTAssertFalse(replay.isFullSession)
    }

    func testCaptureError_whenBufferingAndNotSampled_shouldNotCaptureReplay() throws {
        // -- Arrange --
        startSDK(sessionSampleRate: 0, errorSampleRate: 1) { options in
            options.sampleRate = 0
        }
        let replay = try XCTUnwrap(getSut().sessionReplay)

        // -- Act --
        SentrySDK.capture(error: NSError(domain: "Error", code: 1))

        // -- Assert --
        XCTAssertFalse(replay.isFullSession)
    }

    func testCaptureError_whenBuffering_shouldCaptureReplay() throws {
        // -- Arrange --
        startSDK(sessionSampleRate: 0, errorSampleRate: 1)
        let replay = try XCTUnwrap(getSut().sessionReplay)

        // -- Act --
        SentrySDK.capture(error: NSError(domain: "Error", code: 1))

        // -- Assert --
        XCTAssertTrue(replay.isFullSession)
    }

    func testCaptureFeedback_whenBuffering_shouldCaptureReplayAndAssociateFeedback() throws {
        // -- Arrange --
        var capturedEvent: Event?
        startSDK(sessionSampleRate: 0, errorSampleRate: 1)
        globalEventProcessor.add { event in
            guard event.type == "feedback" else { return event }
            capturedEvent = event
            return nil
        }
        let replay = try XCTUnwrap(getSut().sessionReplay)
        let replayId = try XCTUnwrap(replay.sessionReplayId).sentryIdString

        // -- Act --
        SentrySDK.capture(feedback: SentryFeedback(message: "Something went wrong", name: nil, email: nil))

        // -- Assert --
        XCTAssertTrue(replay.isFullSession)
        XCTAssertEqual((contextEntry(capturedEvent?.context?["feedback"]))?["replay_id"] as? String, replayId)
        XCTAssertEqual((contextEntry(capturedEvent?.context?["replay"]))?["replay_id"] as? String, replayId)
    }

    func testCaptureFeedback_whenCalledOnClient_shouldNotCaptureGlobalReplay() throws {
        // -- Arrange --
        var capturedEvent: Event?
        startSDK(sessionSampleRate: 0, errorSampleRate: 1)
        let client = try XCTUnwrap(SentrySDKInternal.currentHub().getClient())
        let replay = try XCTUnwrap(getSut().sessionReplay)
        globalEventProcessor.add { event in
            guard event.type == "feedback" else { return event }
            capturedEvent = event
            return nil
        }

        // -- Act --
        client.captureSerializedFeedback(
            ["message": "Feedback"], withEventId: SentryId().sentryIdString,
            attachments: [], scope: Scope())

        // -- Assert --
        XCTAssertNotNil(capturedEvent)
        XCTAssertFalse(replay.isFullSession)
        XCTAssertNil((contextEntry(capturedEvent?.context?["feedback"]))?["replay_id"])
    }

    func testCaptureFeedback_whenHubHasNoReplayIntegration_shouldNotCaptureOtherHubsReplay() throws {
        // -- Arrange --
        var capturedEvent: Event?
        startSDK(sessionSampleRate: 0, errorSampleRate: 1)
        let client = try XCTUnwrap(SentrySDKInternal.currentHub().getClient())
        let hub = SentryHubInternal(client: client, andScope: Scope())
        let replay = try XCTUnwrap(getSut().sessionReplay)
        globalEventProcessor.add { event in
            guard event.type == "feedback" else { return event }
            capturedEvent = event
            return nil
        }

        // -- Act --
        hub.captureSerializedFeedback(
            ["message": "Feedback"], withEventId: SentryId().sentryIdString, attachments: [])

        // -- Assert --
        XCTAssertNotNil(capturedEvent)
        XCTAssertFalse(replay.isFullSession)
        XCTAssertNil((contextEntry(capturedEvent?.context?["feedback"]))?["replay_id"])
    }

    func testCaptureFeedback_whenReplayDisabled_shouldNotAssociateReplay() {
        // -- Arrange --
        var capturedEvent: Event?
        startSDK(sessionSampleRate: 0, errorSampleRate: 0)
        globalEventProcessor.add { event in
            guard event.type == "feedback" else { return event }
            capturedEvent = event
            return nil
        }

        // -- Act --
        SentrySDK.capture(feedback: SentryFeedback(message: "Feedback", name: nil, email: nil))

        // -- Assert --
        XCTAssertNotNil(capturedEvent)
        XCTAssertNil((contextEntry(capturedEvent?.context?["feedback"]))?["replay_id"])
        XCTAssertNil(capturedEvent?.context?["replay"])
    }

    func testCaptureFeedback_whenSamplingRejectsBuffer_shouldNotAssociateReplay() throws {
        // -- Arrange --
        var capturedEvent: Event?
        SentryDependencyContainer.sharedInstance().random = TestRandom(value: 0.9)
        startSDK(sessionSampleRate: 0, errorSampleRate: 0.5)
        globalEventProcessor.add { event in
            guard event.type == "feedback" else { return event }
            capturedEvent = event
            return nil
        }

        // -- Act --
        SentrySDK.capture(feedback: SentryFeedback(message: "Feedback", name: nil, email: nil, source: .custom))

        // -- Assert --
        XCTAssertFalse(try XCTUnwrap(getSut().sessionReplay).isFullSession)
        XCTAssertNotNil(capturedEvent)
        XCTAssertNil((contextEntry(capturedEvent?.context?["feedback"]))?["replay_id"])
        XCTAssertNil(capturedEvent?.context?["replay"])
    }

    func testCaptureFeedback_whenBufferManuallyStartedWithZeroRate_shouldNotSampleReplay() throws {
        // -- Arrange --
        SentryDependencyContainer.sharedInstance().random = TestRandom(value: 0)
        startSDK(sessionSampleRate: 0, errorSampleRate: 0)
        let integration = try getSut()
        integration.startBuffering()
        waitForReplayCommand()
        globalEventProcessor.add { event in event.type == "feedback" ? nil : event }

        // -- Act --
        SentrySDK.capture(feedback: SentryFeedback(message: "Feedback", name: nil, email: nil))

        // -- Assert --
        XCTAssertFalse(try XCTUnwrap(integration.sessionReplay).isFullSession)
    }

    #if os(iOS)
    func testFeedbackForm_whenOpenedWithoutSubmitting_shouldCaptureReplay() throws {
        // -- Arrange --
        startSDK(sessionSampleRate: 0, errorSampleRate: 1)
        let replay = try XCTUnwrap(getSut().sessionReplay)
        let form = SentryUserFeedbackFormController()

        // -- Act --
        form.beginAppearanceTransition(true, animated: false)
        form.endAppearanceTransition()

        // -- Assert --
        XCTAssertTrue(replay.isFullSession)
    }

    func testFeedbackForm_whenReplayChangesBeforeSubmission_shouldKeepOpeningReplayId() throws {
        // -- Arrange --
        var capturedEvent: Event?
        startSDK(sessionSampleRate: 0, errorSampleRate: 1)
        globalEventProcessor.add { event in
            guard event.type == "feedback" else { return event }
            capturedEvent = event
            return nil
        }
        let replayId = try XCTUnwrap(getSut().sessionReplay?.sessionReplayId).sentryIdString
        let form = SentryUserFeedbackFormController()
        form.beginAppearanceTransition(true, animated: false)
        form.endAppearanceTransition()
        form.viewModel.messageTextView.text = "Something went wrong"
        SentrySDKInternal.currentHub().endSession()
        SentrySDKInternal.currentHub().startSession()

        // -- Act --
        form.submitFeedback()

        // -- Assert --
        XCTAssertEqual((contextEntry(capturedEvent?.context?["feedback"]))?["replay_id"] as? String, replayId)
        XCTAssertEqual((contextEntry(capturedEvent?.context?["replay"]))?["replay_id"] as? String, replayId)
        XCTAssertFalse(try XCTUnwrap(getSut().sessionReplay).isFullSession)
    }
    func testFeedbackForm_whenOpeningSampleRejected_shouldKeepBufferIdWithoutResampling() throws {
        // -- Arrange --
        var capturedEvent: Event?
        let random = TestRandom(value: 0.9)
        SentryDependencyContainer.sharedInstance().random = random
        startSDK(sessionSampleRate: 0, errorSampleRate: 0.5)
        globalEventProcessor.add { event in
            guard event.type == "feedback" else { return event }
            capturedEvent = event
            return nil
        }
        let form = SentryUserFeedbackFormController()
        form.beginAppearanceTransition(true, animated: false)
        form.endAppearanceTransition()
        form.viewModel.messageTextView.text = "Feedback"
        let replayId = try XCTUnwrap(getSut().sessionReplay?.sessionReplayId).sentryIdString
        random.value = 0

        // -- Act --
        form.beginAppearanceTransition(true, animated: false)
        form.endAppearanceTransition()
        form.submitFeedback()

        // -- Assert --
        XCTAssertFalse(try XCTUnwrap(getSut().sessionReplay).isFullSession)
        XCTAssertEqual((contextEntry(capturedEvent?.context?["feedback"]))?["replay_id"] as? String, replayId)
        XCTAssertEqual((contextEntry(capturedEvent?.context?["replay"]))?["replay_id"] as? String, replayId)
    }

    func testFeedbackForm_whenReopenedAfterRejection_shouldSampleAgain() throws {
        // -- Arrange --
        let random = TestRandom(value: 0.9)
        SentryDependencyContainer.sharedInstance().random = random
        startSDK(sessionSampleRate: 0, errorSampleRate: 0.5)
        let form = SentryUserFeedbackFormController()
        form.beginAppearanceTransition(true, animated: false)
        form.endAppearanceTransition()
        form.presentationControllerDidDismiss(UIPresentationController(presentedViewController: form, presenting: nil))
        random.value = 0

        // -- Act --
        form.beginAppearanceTransition(true, animated: false)
        form.endAppearanceTransition()

        // -- Assert --
        XCTAssertTrue(try XCTUnwrap(getSut().sessionReplay).isFullSession)
    }
    #endif

    func testInstallFullSessionReplay() {
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)

        XCTAssertNotNil(sessionReplayIntegration())
        XCTAssertEqual(globalEventProcessor.acceptedEventHandlers.count, 1)
    }

    func testCurrentReplayInfo_whenSessionMode_shouldPersistMode() throws {
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)

        XCTAssertEqual(try currentReplayInfo()["replayType"] as? String, "session")
    }

    func testCurrentReplayInfo_whenBufferMode_shouldPersistMode() throws {
        startSDK(sessionSampleRate: 0, errorSampleRate: 1)

        XCTAssertEqual(try currentReplayInfo()["replayType"] as? String, "buffer")
    }

    func testCurrentReplayInfo_whenBufferConvertsToSession_shouldUpdateMode() throws {
        let dispatchQueue = TestSentryDispatchQueueWrapper()
        dispatchQueue.dispatchAsyncExecutesBlock = false
        SentryDependencyContainer.sharedInstance().dispatchQueueWrapper = dispatchQueue
        startSDK(sessionSampleRate: 0, errorSampleRate: 1)
        let asyncCallsBeforeCapture = dispatchQueue.dispatchAsyncCalled

        XCTAssertTrue(try XCTUnwrap(getSut().sessionReplay).captureReplay())
        XCTAssertEqual(dispatchQueue.dispatchAsyncCalled, asyncCallsBeforeCapture + 1)
        let currentInfo = try currentReplayInfo()
        XCTAssertEqual(currentInfo["replayType"] as? String, "buffer")

        writeReplayCheckpointFromCrashCallback()
        var crashInfo = SentryCrashReplay()
        let sessionPath = try XCTUnwrap(currentInfo["path"] as? String)
        let crashInfoPath = "\(replayFolder())/\(sessionPath)/crashInfo"
        XCTAssertTrue(sentrySessionReplaySync_readInfo(&crashInfo, crashInfoPath))
        XCTAssertEqual(SentryReplayType(crashReplayType: crashInfo.replayType), .session)

        dispatchQueue.invokeLastDispatchAsync()
        XCTAssertEqual(try currentReplayInfo()["replayType"] as? String, "session")
    }

    func testCurrentReplayInfo_whenQueuedUpdateIsStale_shouldNotUpdateNewReplay() throws {
        let dispatchQueue = TestSentryDispatchQueueWrapper()
        dispatchQueue.dispatchAsyncExecutesBlock = false
        let options = Options()
        options.dsn = "https://user@test.com/test"
        options.cacheDirectoryPath = FileManager.default.temporaryDirectory.path
        let fileManager = try SentryFileManager(
            options: options,
            dateProvider: dateProvider,
            dispatchQueueWrapper: dispatchQueue
        )
        let sut = SessionReplayFileManager(fileManager: fileManager, sharedDispatchQueue: dispatchQueue)

        let firstReplayId = SentryId()
        let firstDirectory = try XCTUnwrap(sut.createSessionDirectory())
        sut.saveCurrentSessionInfo(
            firstReplayId,
            path: firstDirectory.path,
            options: options.sessionReplay,
            replayType: .buffer
        )
        sut.updateCurrentReplayType(.session, replayId: firstReplayId)

        let secondReplayId = SentryId()
        let secondDirectory = try XCTUnwrap(sut.createSessionDirectory())
        sut.saveCurrentSessionInfo(
            secondReplayId,
            path: secondDirectory.path,
            options: options.sessionReplay,
            replayType: .buffer
        )
        dispatchQueue.invokeLastDispatchAsync()

        let currentInfo = try currentReplayInfo()
        XCTAssertEqual(currentInfo["replayId"] as? String, secondReplayId.sentryIdString)
        XCTAssertEqual(currentInfo["replayType"] as? String, "buffer")
    }

    func testRunLoopScheduler_whenStaleStopRunsAfterNewStart_shouldKeepNewObserver() {
        let oldToken = NSObject()
        let newToken = NSObject()
        var oldCaptures = 0
        var newCaptures = 0

        captureScheduler.start(token: oldToken) { _ in oldCaptures += 1 }
        captureScheduler.start(token: newToken) { _ in newCaptures += 1 }
        captureScheduler.stop(token: oldToken)

        observationBlock?(testObserver, .afterWaiting)
        observationBlock?(testObserver, .beforeWaiting)

        XCTAssertEqual(oldCaptures, 0)
        XCTAssertEqual(newCaptures, 1)
    }
    
    func testInstallNoSwizzlingNoTouchTracker() {
        startSDK(sessionSampleRate: 1, errorSampleRate: 0, enableSwizzling: false)
        guard let integration = sessionReplayIntegration() else {
            XCTFail("Could not find session replay integration")
            return
        }
        XCTAssertNil(integration.getTouchTracker())
    }
    
    func testInstallWithSwizzlingHasTouchTracker() throws {
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        let sut = try getSut()
        XCTAssertNotNil(sut.getTouchTracker())
    }
    
    func testInstallFullSessionReplayButDontRunBecauseOfRandom() throws {
        SentryDependencyContainer.sharedInstance().random = TestRandom(value: 0.3)
        startSDK(sessionSampleRate: 0.2, errorSampleRate: 0)
        XCTAssertNotNil(sessionReplayIntegration())
        XCTAssertEqual(globalEventProcessor.acceptedEventHandlers.count, 1)
        let sut = try getSut()
        XCTAssertNil(sut.sessionReplay)
    }

    func testApplicationDidBecomeActive_whenStartIsNotPending_shouldNotStartReplay() throws {
        // -- Arrange --
        SentryDependencyContainer.sharedInstance().random = TestRandom(value: 0.3)
        startSDK(sessionSampleRate: 0.2, errorSampleRate: 0)

        let sut = try getSut()
        XCTAssertNil(sut.sessionReplay)

        // -- Act --
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)

        // -- Assert --
        XCTAssertNil(sut.sessionReplay)
    }
    
    func testInstallFullSessionReplayBecauseOfRandom() throws {
        SentryDependencyContainer.sharedInstance().random = TestRandom(value: 0.1)
        
        startSDK(sessionSampleRate: 0.3, errorSampleRate: 0)

        XCTAssertNotNil(sessionReplayIntegration())
        XCTAssertEqual(globalEventProcessor.acceptedEventHandlers.count, 1)
        let sut = try getSut()
        XCTAssertNotNil(sut.sessionReplay)
    }

    func testInstallErrorReplay() {
        startSDK(sessionSampleRate: 0, errorSampleRate: 0.1)
        XCTAssertNotNil(sessionReplayIntegration())
        XCTAssertEqual(globalEventProcessor.acceptedEventHandlers.count, 1)
    }
    
    func testWaitForNotificationWithNoWindow() throws {
        uiApplication.windows = nil
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        
        let sut = try getSut()
        
        XCTAssertNil(sut.sessionReplay)
        uiApplication.windows = [UIWindow()]
        NotificationCenter.default.post(name: UIScene.didActivateNotification, object: nil)
        XCTAssertNotNil(sut.sessionReplay)
    }

    func testStartBuffering_whenFullSessionStartIsPending_shouldKeepFullSessionMode() throws {
        // -- Arrange --
        uiApplication.windows = nil
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        let sut = try getSut()
        XCTAssertNil(sut.sessionReplay)

        // -- Act --
        sut.startBuffering()
        uiApplication.windows = [UIWindow()]
        NotificationCenter.default.post(name: UIScene.didActivateNotification, object: nil)

        // -- Assert --
        XCTAssertTrue(try XCTUnwrap(sut.sessionReplay).isFullSession)
    }

    func testFlush_whenBufferStartIsPending_shouldPromoteToFullSessionMode() throws {
        // -- Arrange --
        uiApplication.windows = nil
        startSDK(sessionSampleRate: 0, errorSampleRate: 0)
        let sut = try getSut()
        sut.startBuffering()
        XCTAssertNil(sut.sessionReplay)

        // -- Act --
        sut.flush()
        uiApplication.windows = [UIWindow()]
        NotificationCenter.default.post(name: UIScene.didActivateNotification, object: nil)

        // -- Assert --
        XCTAssertTrue(try XCTUnwrap(sut.sessionReplay).isFullSession)
    }

    func testRunReplayForAvailableWindow_whenPendingStartAndSessionEnds_shouldNotStartAfterLifecycleNotification() throws {
        // -- Arrange --
        uiApplication.windows = nil
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)

        let sut = try getSut()
        XCTAssertNil(sut.sessionReplay)

        // -- Act --
        SentrySDKInternal.currentHub().endSession()
        uiApplication.windows = [UIWindow()]
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.post(name: UIScene.didActivateNotification, object: nil)

        // -- Assert --
        XCTAssertNil(sut.sessionReplay)
    }

    func testApplicationDidBecomeActive_whenSessionRestartWasDelayed_shouldStartReplay() throws {
        // -- Arrange --
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)

        let sut = try getSut()
        XCTAssertNotNil(sut.sessionReplay)
        SentrySDKInternal.currentHub().endSession()
        XCTAssertNil(sut.sessionReplay)
        uiApplication.windows = nil
        SentrySDKInternal.currentHub().startSession()
        XCTAssertNil(sut.sessionReplay)

        // -- Act --
        uiApplication.windows = [UIWindow()]
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)

        // -- Assert --
        XCTAssertNotNil(sut.sessionReplay)
    }
    
    func testPauseAndResumeForApplicationStateChange() throws {
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        
        let sut = try getSut()
        
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertFalse(sut.sessionReplay?.isRunning ?? true)
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        XCTAssertTrue(sut.sessionReplay?.isRunning ?? false)
    }

    func testManualPause_whenApplicationForegrounds_shouldRemainPausedUntilManualResume() throws {
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        let sut = try getSut()

        sut.pause()
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)

        XCTAssertFalse(sut.sessionReplay?.isRunning ?? true)

        sut.resume()

        XCTAssertTrue(sut.sessionReplay?.isRunning ?? false)
    }

    func testStartAfterSessionEnd_whenManuallyPaused_shouldStartNewReplay() throws {
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        let sut = try getSut()

        sut.pause()
        sut.sentrySessionEnded(session: SentrySession(releaseName: "", distinctId: ""))
        sut.start()

        XCTAssertTrue(sut.sessionReplay?.isRunning ?? false)
    }

    func testFlushAfterSessionEnd_whenManuallyPaused_shouldStartPausedReplay() throws {
        // -- Arrange --
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        let sut = try getSut()
        sut.pause()
        sut.sentrySessionEnded(session: SentrySession(releaseName: "", distinctId: ""))
        XCTAssertNil(sut.sessionReplay)

        // -- Act --
        sut.flush()

        // -- Assert --
        XCTAssertNotNil(sut.sessionReplay)
        XCTAssertFalse(sut.sessionReplay?.isRunning ?? true)
    }

    func testStopWhenManuallyPaused_shouldClearPauseForAutomaticSessionRestart() throws {
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        let sut = try getSut()

        sut.pause()
        sut.stop()
        sut.sentrySessionStarted(session: SentrySession(releaseName: "", distinctId: ""))

        XCTAssertTrue(sut.sessionReplay?.isRunning ?? false)
    }

    func testStartWithActiveManuallyPausedReplay_shouldRemainPaused() throws {
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        let sut = try getSut()
        let sessionReplay = try XCTUnwrap(sut.sessionReplay)

        sut.pause()
        sut.start()
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)

        XCTAssertIdentical(sut.sessionReplay, sessionReplay)
        XCTAssertFalse(sessionReplay.isRunning)
    }

    func testPause_whenReplayRunning_shouldDisableTouchTracking() throws {
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        let touchTracker = try XCTUnwrap(getSut().getTouchTracker())

        SentrySDK.replay.pause()
        waitForReplayCommand()

        XCTAssertFalse(touchTracker.isEnabled)
    }

    func testResume_whenReplayPaused_shouldEnableTouchTracking() throws {
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        let touchTracker = try XCTUnwrap(getSut().getTouchTracker())
        SentrySDK.replay.pause()
        waitForReplayCommand()

        SentrySDK.replay.resume()
        waitForReplayCommand()

        XCTAssertTrue(touchTracker.isEnabled)
    }

    func testPauseTouchTracking_whenSessionRunning_shouldStopTouchesAndKeepCapturing() throws {
        // -- Arrange --
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        let sut = try getSut()
        let touchTracker = try XCTUnwrap(sut.getTouchTracker())
        XCTAssertTrue(touchTracker.isTracking)

        // -- Act --
        SentrySDK.replay.pauseTouchTracking()
        waitForReplayCommand()

        // -- Assert --
        XCTAssertFalse(touchTracker.isTracking)
        XCTAssertTrue(try XCTUnwrap(sut.sessionReplay).isRunning)
    }

    func testPauseTouchTracking_whenBuffering_shouldStopTouchesAndKeepCapturing() throws {
        // -- Arrange --
        startSDK(sessionSampleRate: 0, errorSampleRate: 1)
        let sut = try getSut()
        let touchTracker = try XCTUnwrap(sut.getTouchTracker())
        let sessionReplay = try XCTUnwrap(sut.sessionReplay)
        XCTAssertFalse(sessionReplay.isFullSession)

        // -- Act --
        SentrySDK.replay.pauseTouchTracking()
        waitForReplayCommand()

        // -- Assert --
        XCTAssertFalse(touchTracker.isTracking)
        XCTAssertTrue(sessionReplay.isRunning)
    }

    func testResume_whenTouchTrackingPaused_shouldNotResumeTouchTracking() throws {
        // -- Arrange --
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        let sut = try getSut()
        let touchTracker = try XCTUnwrap(sut.getTouchTracker())
        SentrySDK.replay.pauseTouchTracking()
        SentrySDK.replay.pause()

        // -- Act --
        SentrySDK.replay.resume()
        waitForReplayCommand()

        // -- Assert --
        XCTAssertTrue(try XCTUnwrap(sut.sessionReplay).isRunning)
        XCTAssertFalse(touchTracker.isTracking)
    }

    func testResumeTouchTracking_whenReplayPaused_shouldWaitForResume() throws {
        // -- Arrange --
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        let sut = try getSut()
        let touchTracker = try XCTUnwrap(sut.getTouchTracker())
        SentrySDK.replay.pauseTouchTracking()
        SentrySDK.replay.pause()

        // -- Act --
        SentrySDK.replay.resumeTouchTracking()
        waitForReplayCommand()

        // -- Assert --
        XCTAssertFalse(touchTracker.isTracking)

        // -- Act --
        SentrySDK.replay.resume()
        waitForReplayCommand()

        // -- Assert --
        XCTAssertTrue(touchTracker.isTracking)
    }

    func testPauseTouchTracking_whenNewReplayStarts_shouldKeepTouchTrackingPaused() throws {
        // -- Arrange --
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        let sut = try getSut()
        let touchTracker = try XCTUnwrap(sut.getTouchTracker())
        let firstReplay = try XCTUnwrap(sut.sessionReplay)
        SentrySDK.replay.pauseTouchTracking()
        waitForReplayCommand()

        // -- Act --
        sut.stop()
        sut.start()

        // -- Assert --
        let secondReplay = try XCTUnwrap(sut.sessionReplay)
        XCTAssertNotIdentical(firstReplay, secondReplay)
        XCTAssertTrue(secondReplay.isRunning)
        XCTAssertFalse(touchTracker.isTracking)
    }

    func testPauseTouchTracking_whenCalledBeforeReplayStarts_shouldStartWithTouchTrackingPaused() throws {
        // -- Arrange --
        startSDK(sessionSampleRate: 0, errorSampleRate: 0)
        let sut = try getSut()
        let touchTracker = try XCTUnwrap(sut.getTouchTracker())
        XCTAssertNil(sut.sessionReplay)
        SentrySDK.replay.pauseTouchTracking()
        waitForReplayCommand()

        // -- Act --
        sut.start()

        // -- Assert --
        XCTAssertTrue(try XCTUnwrap(sut.sessionReplay).isRunning)
        XCTAssertFalse(touchTracker.isTracking)
    }

    func testResumeTouchTracking_whenReplayRunning_shouldResumeTouchTracking() throws {
        // -- Arrange --
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        let touchTracker = try XCTUnwrap(getSut().getTouchTracker())
        SentrySDK.replay.pauseTouchTracking()

        // -- Act --
        SentrySDK.replay.resumeTouchTracking()
        waitForReplayCommand()

        // -- Assert --
        XCTAssertTrue(touchTracker.isTracking)
    }

    func testStopReplayAtEndOfSession() throws {
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        
        let sut = try getSut()
        XCTAssertNotNil(sut.sessionReplay)
        SentrySDKInternal.currentHub().endSession()
        XCTAssertNil(sut.sessionReplay)
    }
    
    func testStartFullSessionForError() throws {
        startSDK(sessionSampleRate: 0, errorSampleRate: 1)
        let sut = try getSut()
        
        XCTAssertFalse(sut.sessionReplay?.isFullSession ?? true)
        SentrySDK.capture(error: NSError(domain: "", code: 1))
        XCTAssertTrue(sut.sessionReplay?.isFullSession ?? false)
    }
    
    func testRestartReplayWithNewSession() throws {
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        
        let sut = try getSut()
        XCTAssertNotNil(sut.sessionReplay)
        SentrySDKInternal.currentHub().endSession()
        XCTAssertNil(sut.sessionReplay)
        SentrySDKInternal.currentHub().startSession()
        XCTAssertNotNil(sut.sessionReplay)
    }
    
    func testRestartReplayWithNewSessionClosePreviousReplay() throws {
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        
        let sut = try getSut()
        SentrySDKInternal.currentHub().startSession()
        XCTAssertNotNil(sut.sessionReplay)
        let oldSessionReplay = sut.sessionReplay
        XCTAssertTrue(oldSessionReplay?.isRunning ?? false)
        SentrySDKInternal.currentHub().startSession()
        XCTAssertFalse(oldSessionReplay?.isRunning ?? true)
    }
    
    func testScreenNameFromSentryUIApplication() throws {
        startSDK(sessionSampleRate: 1, errorSampleRate: 1)
        let sut = try getSut()
        uiApplication._relevantViewControllerNames = ["Test Screen"]
        XCTAssertEqual(sut.currentScreenNameForSessionReplay(), "Test Screen")
    }
    
    func testScreenNameFromSentryScope() throws {
        startSDK(sessionSampleRate: 1, errorSampleRate: 1)
        
        SentrySDKInternal.currentHub().configureScope { scope in
            scope.currentScreen = "Scope Screen"
        }
        
        let sut = try getSut()
        uiApplication._relevantViewControllerNames = ["Test Screen"]
        XCTAssertEqual(sut.currentScreenNameForSessionReplay(), "Scope Screen")
    }
    
    func testLegacyReplayWithoutMode_shouldInferSessionFromCrashInfo() throws {
        try createLastSessionReplay()
        startSDK(sessionSampleRate: 0, errorSampleRate: 0)

        let replay = try XCTUnwrap(captureCrashReplay().replay)

        XCTAssertEqual(replay.replay.replayType, .session)
        XCTAssertEqual(replay.recording.segmentId, 2)
        XCTAssertEqual(replay.replay.replayStartTimestamp, Date(timeIntervalSinceReferenceDate: 4))
    }

    func testSessionReplayForCrash_withCompletedSegmentAndStaleBufferType_shouldRecoverAsSession() throws {
        try createLastSessionReplay(
            errorSampleRate: 0,
            replayType: .buffer,
            crashSafeReplayType: .session
        )
        startSDK(sessionSampleRate: 0, errorSampleRate: 0)

        let replay = try XCTUnwrap(captureCrashReplay().replay)

        XCTAssertEqual(replay.replay.replayType, .session)
        XCTAssertEqual(replay.recording.segmentId, 2)
    }

    func testSessionReplayForCrash_whenPromotedBeforeFirstSegment_shouldRecoverBufferedWindowAsSession() throws {
        try createLastSessionReplay(
            writeSessionInfo: false,
            errorSampleRate: 0,
            frameTimestamps: Array(1...10),
            replayType: .buffer,
            crashSafeReplayType: .session
        )
        startSDK(sessionSampleRate: 0, errorSampleRate: 0)

        let replay = try XCTUnwrap(captureCrashReplay().replay)

        XCTAssertEqual(replay.replay.replayType, .session)
        XCTAssertEqual(replay.recording.segmentId, 0)
        XCTAssertEqual(replay.replay.replayStartTimestamp, Date(timeIntervalSinceReferenceDate: 1))
    }

    func testSessionReplayForCrash_withoutCompletedSegmentAndZeroRates_shouldRecover() throws {
        try createLastSessionReplay(
            writeSessionInfo: false,
            errorSampleRate: 0,
            replayType: .session
        )
        startSDK(sessionSampleRate: 0, errorSampleRate: 0)

        let result = try captureCrashReplay()
        let replay = try XCTUnwrap(result.replay)

        XCTAssertEqual(replay.replay.replayType, .session)
        XCTAssertEqual(replay.recording.segmentId, 0)
        XCTAssertEqual(
            (contextEntry(result.crash.context?["replay"]))?["replay_id"] as? String,
            replay.replay.eventId.sentryIdString
        )
    }

    func testBufferReplayForCrash() throws {
        class CustomBreadcrumbConverter: NSObject, SentryReplayBreadcrumbConverter {
            func convert(from breadcrumb: Breadcrumb) -> (any SentryRRWebEventProtocol)? {
                guard let timestamp = breadcrumb.timestamp else { return nil }
                return SentryRRWebBreadcrumbEvent(timestamp: timestamp, category: "custom.recovered")
            }
        }

        try createLastSessionReplay(writeSessionInfo: false)
        
        SentryDependencyContainer.sharedInstance().sessionReplayBreadcrumbConverter = CustomBreadcrumbConverter()
        startSDK(sessionSampleRate: 1, errorSampleRate: 1)
        
        let client = SentryClient(options: try XCTUnwrap(SentrySDK.startOption))
        let scope = Scope()
        let hub = TestHub(client: client, andScope: scope)
        SentrySDKInternal.setCurrentHub(hub)
        let expectation = expectation(description: "Replay to be captured")
        hub.onReplayCapture = {
            expectation.fulfill()
        }
        
        let crash = Event(error: NSError(domain: "Error", code: 1))
        crash.context = [:]
        crash.isFatalEvent = true
        crash.breadcrumbs = [
            .custom(date: Date(timeIntervalSinceReferenceDate: 4)),
            .custom(date: Date(timeIntervalSinceReferenceDate: 6))
        ]
        globalEventProcessor.reportAccepted(crash)
        
        wait(for: [expectation], timeout: 10)
        XCTAssertEqual(hub.capturedReplayRecordingVideo.count, 1)
        
        let replayInfo = try XCTUnwrap(hub.capturedReplayRecordingVideo.first)
        XCTAssertEqual(replayInfo.replay.replayType, SentryReplayType.buffer)
        XCTAssertEqual(replayInfo.recording.segmentId, 0)
        XCTAssertEqual(replayInfo.replay.replayStartTimestamp, Date(timeIntervalSinceReferenceDate: 5))

        let breadcrumbs = replayInfo.recording.events.compactMap { $0 as? SentryRRWebBreadcrumbEvent }
        XCTAssertEqual(breadcrumbs.count, 1)
        XCTAssertEqual(
            (breadcrumbs.first?.data?["payload"] as? [String: Any])?["timestamp"] as? TimeInterval,
            Date(timeIntervalSinceReferenceDate: 6).timeIntervalSince1970
        )
        XCTAssertEqual((breadcrumbs.first?.data?["payload"] as? [String: Any])?["category"] as? String, "custom.recovered")
    }

    func testBufferReplayForCrashUsesConfiguredBreadcrumbConverter() throws {
        class CustomBreadcrumbConverter: NSObject, SentryReplayBreadcrumbConverter {
            func convert(from breadcrumb: Breadcrumb) -> (any SentryRRWebEventProtocol)? {
                guard let timestamp = breadcrumb.timestamp else { return nil }
                return SentryRRWebBreadcrumbEvent(timestamp: timestamp, category: "custom.configured")
            }
        }

        try createLastSessionReplay(writeSessionInfo: false)
        startSDK(sessionSampleRate: 1, errorSampleRate: 1)
        SentrySDK.internal.replay.configure(breadcrumbConverter: CustomBreadcrumbConverter(), screenshotProvider: nil)

        let client = SentryClient(options: try XCTUnwrap(SentrySDK.startOption))
        let scope = Scope()
        let hub = TestHub(client: client, andScope: scope)
        SentrySDKInternal.setCurrentHub(hub)
        let expectation = expectation(description: "Replay to be captured")
        hub.onReplayCapture = {
            expectation.fulfill()
        }

        let crash = Event(error: NSError(domain: "Error", code: 1))
        crash.context = [:]
        crash.isFatalEvent = true
        crash.breadcrumbs = [
            .custom(date: Date(timeIntervalSinceReferenceDate: 6))
        ]
        globalEventProcessor.reportAccepted(crash)

        wait(for: [expectation], timeout: 10)
        let replayInfo = try XCTUnwrap(hub.capturedReplayRecordingVideo.first)
        let breadcrumbs = replayInfo.recording.events.compactMap { $0 as? SentryRRWebBreadcrumbEvent }
        XCTAssertEqual(breadcrumbs.count, 1)
        XCTAssertEqual((breadcrumbs.first?.data?["payload"] as? [String: Any])?["category"] as? String, "custom.configured")
    }

    func testBufferReplayForCrash_usesNewestFramesWhenRecoveredBufferSpansMoreThanErrorDuration() throws {
        try createLastSessionReplay(writeSessionInfo: false, frameTimestamps: [0, 50, 100])

        startSDK(sessionSampleRate: 1, errorSampleRate: 1)

        let client = SentryClient(options: try XCTUnwrap(SentrySDK.startOption))
        let scope = Scope()
        let hub = TestHub(client: client, andScope: scope)
        SentrySDKInternal.setCurrentHub(hub)
        let expectation = expectation(description: "Replay to be captured")
        hub.onReplayCapture = {
            expectation.fulfill()
        }

        let crash = Event(error: NSError(domain: "Error", code: 1))
        crash.context = [:]
        crash.isFatalEvent = true
        globalEventProcessor.reportAccepted(crash)

        wait(for: [expectation], timeout: 10)

        let replayInfo = try XCTUnwrap(hub.capturedReplayRecordingVideo.first)
        XCTAssertEqual(replayInfo.replay.replayType, SentryReplayType.buffer)
        XCTAssertEqual(replayInfo.replay.replayStartTimestamp, Date(timeIntervalSinceReferenceDate: 71))
    }
    
    func testBufferReplayForCrash_withPersistedZeroRate_shouldNotRecover() throws {
        try createLastSessionReplay(
            writeSessionInfo: false,
            errorSampleRate: 0,
            replayType: .buffer
        )
        SentryDependencyContainer.sharedInstance().random = TestRandom(value: 0.5)
        startSDK(sessionSampleRate: 0, errorSampleRate: 0)

        XCTAssertNil(try captureCrashReplay(expectCapture: false).replay)
        XCTAssertTrue(FileManager.default.fileExists(atPath: replayFolder() + "/replay.last"))
    }
    
    func testBufferReplayIgnoredBecauseEventDroppedInBeforeSend() throws {
        try createLastSessionReplay(writeSessionInfo: false)
        
        startSDK(sessionSampleRate: 1, errorSampleRate: 1, configure: { options in
            options.beforeSend = { _, _ in
                return nil
            }
        })
        
        let client = SentryClient(options: try XCTUnwrap(SentrySDK.startOption))
        let scope = Scope()
        let hub = TestHub(client: client, andScope: scope)
        SentrySDKInternal.setCurrentHub(hub)
        let expectation = expectation(description: "Replay to be captured")
        expectation.isInverted = true
        hub.onReplayCapture = {
            expectation.fulfill()
        }
        
        let crash = Event(error: NSError(domain: "Error", code: 1))
        crash.context = [:]
        crash.isFatalEvent = true
        try XCTUnwrap(client).capture(event: crash)
        
        wait(for: [expectation], timeout: 1)
        XCTAssertEqual(hub.capturedReplayRecordingVideo.count, 0)
    }
    
    func testConnectivityChanged_whenDisconnected_shouldDispatchPauseToMainQueue() throws {
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        let sut = try getSut()
        let sessionReplay = try XCTUnwrap(sut.sessionReplay)
        let mainQueue = TestSentryDispatchQueueWrapper()
        mainQueue.blockBeforeMainBlock = { false }
        sut.replayProcessingQueue = mainQueue

        sut.connectivityChanged(false, typeDescription: "")

        XCTAssertEqual(mainQueue.blockOnMainInvocations.invocations.count, 1)
        XCTAssertFalse(sessionReplay.isSessionPaused)
        mainQueue.blockOnMainInvocations.invocations.first?()
        XCTAssertTrue(sessionReplay.isSessionPaused)
    }

    func testPauseSessionReplayWithReacheability() throws {
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        let sut = try getSut()
        sut.connectivityChanged(false, typeDescription: "")
        XCTAssertTrue(sut.sessionReplay?.isSessionPaused ?? false)
        sut.connectivityChanged(true, typeDescription: "")
        XCTAssertFalse(sut.sessionReplay?.isSessionPaused ?? false)
    }

    func testConnectivityReconnect_whenApplicationPaused_shouldWaitForForeground() throws {
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        let sut = try getSut()
        let sessionReplay = try XCTUnwrap(sut.sessionReplay)

        sut.connectivityChanged(false, typeDescription: "")
        uiApplication.unsafeApplicationState = .background
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)

        sut.connectivityChanged(true, typeDescription: "")

        XCTAssertFalse(sessionReplay.isSessionPaused)
        XCTAssertFalse(sessionReplay.isRunning)

        uiApplication.unsafeApplicationState = .active
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)

        XCTAssertTrue(sessionReplay.isRunning)
    }

    func testConnectivityReconnect_whenApplicationForegrounded_shouldResume() throws {
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        let sut = try getSut()
        let sessionReplay = try XCTUnwrap(sut.sessionReplay)

        sut.connectivityChanged(false, typeDescription: "")
        uiApplication.unsafeApplicationState = .background
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        uiApplication.unsafeApplicationState = .active
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)

        sut.connectivityChanged(true, typeDescription: "")

        XCTAssertFalse(sessionReplay.isSessionPaused)
        XCTAssertTrue(sessionReplay.isRunning)
    }

    func testConnectivityReconnect_whenSdkStartedInBackground_shouldWaitForForeground() throws {
        uiApplication.unsafeApplicationState = .background
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        let sut = try getSut()
        let sessionReplay = try XCTUnwrap(sut.sessionReplay)

        sut.connectivityChanged(false, typeDescription: "")
        sut.connectivityChanged(true, typeDescription: "")

        XCTAssertFalse(sessionReplay.isSessionPaused)
        XCTAssertFalse(sessionReplay.isRunning)

        uiApplication.unsafeApplicationState = .active
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)

        XCTAssertTrue(sessionReplay.isRunning)
    }

    func testMaskViewFromSDK() throws {
        // -- Arrange --
        class AnotherLabel: UILabel {}

        startSDK(sessionSampleRate: 1, errorSampleRate: 1) { options in
            options.privacy.maskedViewClasses = [AnotherLabel.self]
        }

        // -- Act --
        let redactBuilder = try getSut().viewPhotographer.getRedactBuilder()

        // -- Assert --
        XCTAssertTrue(redactBuilder.containsRedactClass(viewClass: AnotherLabel.self, layerClass: CALayer.self))
    }
    
    func testIgnoreViewFromSDK() throws {
        // -- Arrange --
        class AnotherLabel: UILabel {}

        startSDK(sessionSampleRate: 1, errorSampleRate: 1) { options in
            options.privacy.unmaskedViewClasses = [AnotherLabel.self]
        }

        // -- Act --
        let redactBuilder = try getSut().viewPhotographer.getRedactBuilder()

        // -- Assert --
        XCTAssertTrue(redactBuilder.containsIgnoreClass(AnotherLabel.self))
    }
    
    func testStop() throws {
        startSDK(sessionSampleRate: 1, errorSampleRate: 1)
        let sut = try getSut()
        let sessionReplay = sut.sessionReplay
        XCTAssertTrue(sessionReplay?.isRunning ?? false)
        
        SentrySDK.replay.stop()
        waitForReplayCommand()
        
        XCTAssertFalse(sessionReplay?.isRunning ?? true)
        XCTAssertNil(sut.sessionReplay)
    }
    
    func testStartWithIdleSessionReplay() throws {
        startSDK(sessionSampleRate: 0, errorSampleRate: 0, noIntegrations: true)
        let sut = try getSut()
        XCTAssertNil(sut.sessionReplay)

        SentrySDK.replay.start()
        waitForReplayCommand()

        let sessionReplay = sut.sessionReplay
        XCTAssertTrue(sessionReplay?.isRunning ?? false)
        XCTAssertTrue(sessionReplay?.isFullSession ?? false)
        XCTAssertNotNil(sut.sessionReplay)
    }
    
    func testStartWithSessionReplayRunning() throws {
        startSDK(sessionSampleRate: 1, errorSampleRate: 1)
        let sut = try getSut()
        let sessionReplay = try XCTUnwrap(sut.sessionReplay)
        let replayId = sessionReplay.sessionReplayId
        
        SentrySDK.replay.start()
        waitForReplayCommand()
        
        //Test whether the integration keeps the same instance of the session replay
        XCTAssertEqual(sessionReplay, sut.sessionReplay)
        //Test whether the session Id is still the same
        XCTAssertEqual(sessionReplay.sessionReplayId, replayId)
    }
    
    func testSessionReplayNewSegment_whenReplayRateLimited_shouldDispatchStopToMainQueue() throws {
        let rateLimiter = TestRateLimits()
        SentryDependencyContainer.sharedInstance().rateLimits = rateLimiter
        rateLimiter.rateLimits.append(.replay)
        
        startSDK(sessionSampleRate: 1, errorSampleRate: 1)
        let sut = try getSut()
        let sessionReplay = sut.sessionReplay
        let mainQueue = TestSentryDispatchQueueWrapper()
        mainQueue.blockBeforeMainBlock = { false }
        sut.replayProcessingQueue = mainQueue
        
        XCTAssertTrue(sessionReplay?.isRunning ?? false)
  
        let videoUrl = URL(fileURLWithPath: "video.mp4")
        let videoInfo = SentryVideoInfo(path: videoUrl, height: 1_024, width: 480, duration: 5, frameCount: 5, frameRate: 1, start: Date(), end: Date(), fileSize: 10, screens: [])
        let replayEvent = SentryReplayEvent(eventId: try XCTUnwrap(sut.sessionReplay?.sessionReplayId), replayStartTimestamp: Date(), replayType: .session, segmentId: 0)
        
        sut.sessionReplayNewSegment(replayEvent: replayEvent,
                                                                     replayRecording: SentryReplayRecording(segmentId: 0, video: videoInfo, extraEvents: []),
                                                                     videoUrl: videoUrl)

        XCTAssertEqual(mainQueue.blockOnMainInvocations.invocations.count, 1)
        XCTAssertNotNil(sut.sessionReplay)
        mainQueue.blockOnMainInvocations.invocations.first?()
        XCTAssertFalse(sessionReplay?.isRunning ?? true)
        XCTAssertNil(sut.sessionReplay)
    }

    func testSessionReplayNewSegment_whenRateLimitedSegmentOfStoppedReplay_shouldNotStopCurrentReplay() throws {
        // -- Arrange --
        let rateLimiter = TestRateLimits()
        SentryDependencyContainer.sharedInstance().rateLimits = rateLimiter
        rateLimiter.rateLimits.append(.replay)

        startSDK(sessionSampleRate: 1, errorSampleRate: 1)
        let sut = try getSut()
        let stoppedReplayId = try XCTUnwrap(sut.sessionReplay?.sessionReplayId)
        sut.stop()
        sut.start()
        let currentReplayId = try XCTUnwrap(sut.sessionReplay?.sessionReplayId)
        let mainQueue = TestSentryDispatchQueueWrapper()
        mainQueue.blockBeforeMainBlock = { false }
        sut.replayProcessingQueue = mainQueue

        func sendSegment(replayId: SentryId) {
            let videoUrl = URL(fileURLWithPath: "video.mp4")
            let videoInfo = SentryVideoInfo(path: videoUrl, height: 1_024, width: 480, duration: 5, frameCount: 5, frameRate: 1, start: Date(), end: Date(), fileSize: 10, screens: [])
            let replayEvent = SentryReplayEvent(eventId: replayId, replayStartTimestamp: Date(), replayType: .session, segmentId: 0)
            sut.sessionReplayNewSegment(replayEvent: replayEvent,
                                        replayRecording: SentryReplayRecording(segmentId: 0, video: videoInfo, extraEvents: []),
                                        videoUrl: videoUrl)
        }

        // -- Act & Assert --
        // A late segment of the stopped replay must not stop the current one.
        sendSegment(replayId: stoppedReplayId)
        XCTAssertEqual(mainQueue.blockOnMainInvocations.invocations.count, 0)
        XCTAssertTrue(sut.sessionReplay?.isRunning ?? false)

        // A segment of the current replay still does.
        sendSegment(replayId: currentReplayId)
        XCTAssertEqual(mainQueue.blockOnMainInvocations.invocations.count, 1)
        mainQueue.blockOnMainInvocations.invocations.first?()
        XCTAssertNil(sut.sessionReplay)
    }

    func testSessionReplayNewSegment_whenRateLimitedAfterManualPause_shouldPreservePauseForNextSession() throws {
        let rateLimiter = TestRateLimits()
        SentryDependencyContainer.sharedInstance().rateLimits = rateLimiter
        rateLimiter.rateLimits.append(.replay)

        startSDK(sessionSampleRate: 1, errorSampleRate: 1)
        let sut = try getSut()
        sut.pause()

        let videoUrl = URL(fileURLWithPath: "video.mp4")
        let videoInfo = SentryVideoInfo(path: videoUrl, height: 1_024, width: 480, duration: 5, frameCount: 5, frameRate: 1, start: Date(), end: Date(), fileSize: 10, screens: [])
        let replayEvent = SentryReplayEvent(eventId: try XCTUnwrap(sut.sessionReplay?.sessionReplayId), replayStartTimestamp: Date(), replayType: .session, segmentId: 0)

        sut.sessionReplayNewSegment(replayEvent: replayEvent,
                                    replayRecording: SentryReplayRecording(segmentId: 0, video: videoInfo, extraEvents: []),
                                    videoUrl: videoUrl)
        sut.sentrySessionStarted(session: SentrySession(releaseName: "", distinctId: ""))

        XCTAssertFalse(sut.sessionReplay?.isRunning ?? true)
    }
    
    func testStopBecauseOfAllRateLimit() throws {
        let rateLimiter = TestRateLimits()
        SentryDependencyContainer.sharedInstance().rateLimits = rateLimiter
        rateLimiter.rateLimits.append(.all)
        
        startSDK(sessionSampleRate: 1, errorSampleRate: 1)
        let sut = try getSut()
        let sessionReplay = sut.sessionReplay
        
        XCTAssertTrue(sessionReplay?.isRunning ?? false)
  
        let videoUrl = URL(fileURLWithPath: "video.mp4")
        let videoInfo = SentryVideoInfo(path: videoUrl, height: 1_024, width: 480, duration: 5, frameCount: 5, frameRate: 1, start: Date(), end: Date(), fileSize: 10, screens: [])
        let replayEvent = SentryReplayEvent(eventId: try XCTUnwrap(sut.sessionReplay?.sessionReplayId), replayStartTimestamp: Date(), replayType: .session, segmentId: 0)
        
        sut.sessionReplayNewSegment(replayEvent: replayEvent,
                                    replayRecording: SentryReplayRecording(segmentId: 0, video: videoInfo, extraEvents: []),
                                    videoUrl: videoUrl)
        
        XCTAssertFalse(sessionReplay?.isRunning ?? true)
        XCTAssertNil(sut.sessionReplay)
    }
    
    func testExplicitStartAfterRateLimit() throws {
        let rateLimiter = TestRateLimits()
        SentryDependencyContainer.sharedInstance().rateLimits = rateLimiter
        rateLimiter.rateLimits.append(.all)
        
        startSDK(sessionSampleRate: 1, errorSampleRate: 1)
        let sut = try getSut()
        let sessionReplay = sut.sessionReplay
        
        XCTAssertTrue(sessionReplay?.isRunning ?? false)
  
        let videoUrl = URL(fileURLWithPath: "video.mp4")
        let videoInfo = SentryVideoInfo(path: videoUrl, height: 1_024, width: 480, duration: 5, frameCount: 5, frameRate: 1, start: Date(), end: Date(), fileSize: 10, screens: [])
        let replayEvent = SentryReplayEvent(eventId: try XCTUnwrap(sut.sessionReplay?.sessionReplayId), replayStartTimestamp: Date(), replayType: .session, segmentId: 0)
        
        sut.sessionReplayNewSegment(replayEvent: replayEvent,
                                                                     replayRecording: SentryReplayRecording(segmentId: 0, video: videoInfo, extraEvents: []),
                                                                     videoUrl: videoUrl)
        
        XCTAssertFalse(sessionReplay?.isRunning ?? true)
        XCTAssertNil(sut.sessionReplay)
        
        sut.start()

        XCTAssertTrue(sut.sessionReplay?.isRunning ?? false)
    }
    
    func testStartWithBufferSessionReplay() throws {
        startSDK(sessionSampleRate: 0, errorSampleRate: 1)
        let sut = try getSut()
        let sessionReplay = try XCTUnwrap(sut.sessionReplay)
        let replayId = sessionReplay.sessionReplayId
        
        XCTAssertFalse(sessionReplay.isFullSession)
        SentrySDK.replay.start()
        waitForReplayCommand()
        XCTAssertFalse(sessionReplay.isFullSession)
        XCTAssertEqual(sessionReplay.sessionReplayId, replayId)
    }

    func testStartBufferingWithIdleZeroRateReplay() throws {
        startSDK(sessionSampleRate: 0, errorSampleRate: 0)
        let sut = try getSut()

        sut.startBuffering()

        let sessionReplay = try XCTUnwrap(sut.sessionReplay)
        XCTAssertTrue(sessionReplay.isRunning)
        XCTAssertFalse(sessionReplay.isFullSession)
    }

    func testStartBufferingWithActiveBuffer_shouldKeepReplay() throws {
        startSDK(sessionSampleRate: 0, errorSampleRate: 1)
        let sut = try getSut()
        let sessionReplay = try XCTUnwrap(sut.sessionReplay)
        let replayId = sessionReplay.sessionReplayId

        sut.startBuffering()

        XCTAssertIdentical(sut.sessionReplay, sessionReplay)
        XCTAssertEqual(sessionReplay.sessionReplayId, replayId)
        XCTAssertFalse(sessionReplay.isFullSession)
    }

    func testFlushWithIdleZeroRateReplay_shouldStartSessionMode() throws {
        startSDK(sessionSampleRate: 0, errorSampleRate: 0)
        let sut = try getSut()

        sut.flush()

        let sessionReplay = try XCTUnwrap(sut.sessionReplay)
        XCTAssertTrue(sessionReplay.isRunning)
        XCTAssertTrue(sessionReplay.isFullSession)
    }

    func testFlushWithBuffer_shouldPromoteWithoutSampling() throws {
        startSDK(sessionSampleRate: 0, errorSampleRate: 0)
        let sut = try getSut()
        sut.startBuffering()
        let sessionReplay = try XCTUnwrap(sut.sessionReplay)
        let replayId = sessionReplay.sessionReplayId

        sut.flush()

        XCTAssertIdentical(sut.sessionReplay, sessionReplay)
        XCTAssertEqual(sessionReplay.sessionReplayId, replayId)
        XCTAssertTrue(sessionReplay.isFullSession)
    }

    func testStopThenStart_shouldCreateNewReplayId() throws {
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        let sut = try getSut()
        let replayId = try XCTUnwrap(sut.sessionReplay?.sessionReplayId)

        sut.stop()
        sut.start()

        XCTAssertNotEqual(sut.sessionReplay?.sessionReplayId, replayId)
    }

    func testSessionReplayNewSegment_whenSegmentOfStoppedReplay_shouldNotOverwriteCrashInfo() throws {
        // -- Arrange --
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        let sut = try getSut()
        let stoppedReplayId = try XCTUnwrap(sut.sessionReplay?.sessionReplayId)
        sut.stop()
        sut.start()
        let currentReplayId = try XCTUnwrap(sut.sessionReplay?.sessionReplayId)

        let replayDirectory = try XCTUnwrap(sut.replayDirectory())
        let infoData = try Data(contentsOf: replayDirectory.appendingPathComponent("replay.current"))
        let info = try XCTUnwrap(SentrySerialization.deserializeDictionary(fromJsonData: infoData) as? [String: Any])
        let crashInfoPath = replayDirectory
            .appendingPathComponent(try XCTUnwrap(info["path"] as? String))
            .appendingPathComponent("crashInfo").path

        func sendSegment(replayId: SentryId, segmentId: Int, end: Date) {
            let videoUrl = URL(fileURLWithPath: "video.mp4")
            let videoInfo = SentryVideoInfo(path: videoUrl, height: 1_024, width: 480, duration: 5, frameCount: 5, frameRate: 1, start: end, end: end, fileSize: 10, screens: [])
            let replayEvent = SentryReplayEvent(eventId: replayId, replayStartTimestamp: end, replayType: .session, segmentId: segmentId)
            replayEvent.timestamp = end
            sut.sessionReplayNewSegment(replayEvent: replayEvent,
                                        replayRecording: SentryReplayRecording(segmentId: segmentId, video: videoInfo, extraEvents: []),
                                        videoUrl: videoUrl)
        }

        // -- Act --
        sendSegment(replayId: stoppedReplayId, segmentId: 5, end: Date(timeIntervalSinceReferenceDate: 500))
        sentrySessionReplaySync_writeInfo()
        var afterStoppedSegment = SentryCrashReplay()
        XCTAssertTrue(sentrySessionReplaySync_readInfo(&afterStoppedSegment, crashInfoPath))

        sendSegment(replayId: currentReplayId, segmentId: 1, end: Date(timeIntervalSinceReferenceDate: 100))
        sentrySessionReplaySync_writeInfo()
        var afterCurrentSegment = SentryCrashReplay()
        XCTAssertTrue(sentrySessionReplaySync_readInfo(&afterCurrentSegment, crashInfoPath))

        // -- Assert --
        XCTAssertEqual(afterStoppedSegment.segmentId, 0)
        XCTAssertEqual(afterStoppedSegment.lastSegmentEnd, 0)
        XCTAssertEqual(afterCurrentSegment.segmentId, 1)
        XCTAssertEqual(afterCurrentSegment.lastSegmentEnd, 100)
    }
    
    func testCleanUp() throws {
        // Create 3 old Sessions
        try createLastSessionReplay()
        try createLastSessionReplay()
        try createLastSessionReplay()
        SentryDependencyContainer.sharedInstance().dispatchQueueWrapper = TestSentryDispatchQueueWrapper()
        
        // Start the integration with a configuration that will enable it
        startSDK(sessionSampleRate: 0, errorSampleRate: 1)
        
        // Check whether there is only one old session directory and the current session directory
        let content = try FileManager.default.contentsOfDirectory(atPath: replayFolder()).filter { name in
            !name.hasPrefix("replay") && !name.hasPrefix(".") //remove replay info files and system directories
        }
        
        XCTAssertEqual(content.count, 2)
    }
    
    func testCleanUpWithNoFiles() throws {
        let options = Options()
        options.dsn = "https://user@test.com/test"
        options.cacheDirectoryPath = FileManager.default.temporaryDirectory.path
        
        let dispatchQueue = TestSentryDispatchQueueWrapper()
        SentryDependencyContainer.sharedInstance().dispatchQueueWrapper = dispatchQueue
        SentryDependencyContainer.sharedInstance().fileManager = try SentryFileManager(
            options: options,
            dateProvider: SentryDependencyContainer.sharedInstance().dateProvider,
            dispatchQueueWrapper: dispatchQueue
        )

        if FileManager.default.fileExists(atPath: replayFolder()) {
            try FileManager.default.removeItem(atPath: replayFolder())
        }
        
        // We can't use SentrySDK.start because the dependency container dispatch queue is used for other tasks.
        // Manually starting the integration and initializing it makes the test more controlled.
        _ = SentrySessionReplayIntegration(with: options, dependencies: SentryDependencyContainer.sharedInstance())
        
        XCTAssertEqual(dispatchQueue.dispatchAsyncCalled, 0)
    }
    
    func testPersistScreenshotProviderAndBreadcrumbConverter() throws {
        class CustomImageProvider: NSObject, SentryViewScreenshotProvider {
            func image(view: UIView, onComplete: @escaping ScreenshotCallback) {
                onComplete(UIImage())
            }
        }
        
        class CustomBreadcrumbConverter: NSObject, SentryReplayBreadcrumbConverter {
            func convert(from breadcrumb: Breadcrumb) -> (any SentryRRWebEventProtocol)? {
                return nil
            }
        }
        
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        SentrySDK.internal.replay.configure(breadcrumbConverter: CustomBreadcrumbConverter(),
                                            screenshotProvider: CustomImageProvider())
        let sut = try getSut()
        
        XCTAssertTrue(sut.sessionReplay?.screenshotProvider is CustomImageProvider)
        XCTAssertTrue(sut.sessionReplay?.breadcrumbConverter is CustomBreadcrumbConverter)
        
        sut.stop()
        sut.start()
        
        XCTAssertTrue(sut.sessionReplay?.screenshotProvider is CustomImageProvider)
        XCTAssertTrue(sut.sessionReplay?.breadcrumbConverter is CustomBreadcrumbConverter)
    }
    
    func testSetCustomOptions() throws {
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        
        let sut = try getSut()
        SentrySDK.internal.replay.setTags(["someOption": "someValue"])
        
        let sessionReplay = try XCTUnwrap(sut.sessionReplay)
        XCTAssertEqual(sessionReplay.replayTags?["someOption"] as? String, "someValue")
    }

    func testSetCustomOptions_whenNoSessionRunning_shouldApplyToNextSession() throws {
        // -- Arrange --
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        let sut = try getSut()
        sut.stop()
        XCTAssertNil(sut.sessionReplay)

        // -- Act --
        SentrySDK.internal.replay.setTags(["someOption": "someValue"])
        sut.start()

        // -- Assert --
        let sessionReplay = try XCTUnwrap(sut.sessionReplay)
        XCTAssertEqual(sessionReplay.replayTags?["someOption"] as? String, "someValue")
    }

    func testSetCustomOptions_whenSessionRestarted_shouldApplyToNewSession() throws {
        // -- Arrange --
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        let sut = try getSut()
        SentrySDK.internal.replay.setTags(["someOption": "someValue"])
        let firstSessionReplay = try XCTUnwrap(sut.sessionReplay)

        // -- Act --
        sut.stop()
        sut.start()

        // -- Assert --
        let secondSessionReplay = try XCTUnwrap(sut.sessionReplay)
        XCTAssertFalse(firstSessionReplay === secondSessionReplay)
        XCTAssertEqual(secondSessionReplay.replayTags?["someOption"] as? String, "someValue")
    }

    func testShowMaskPreviewForDebug() throws {
        let sysctl = TestSysctl()
        sysctl.internalIsBeingTraced = true
        SentryDependencyContainer.sharedInstance().sysctlWrapper = sysctl
        let window = UIWindow()
        uiApplication.windows = [window]
        
        startSDK(sessionSampleRate: 0, errorSampleRate: 1)
        let sut = try getSut()
        sut.showMaskPreview(1)
        
        XCTAssertEqual(window.subviews.count, 1, "Mask preview did not appear in production" )
        XCTAssertTrue(window.subviews.first is SentryMaskingPreviewView)
    }

    func testMaskPreview_whenSuperviewResizes_shouldResize() {
        // -- Arrange --
        let superview = UIView(frame: .init(x: 0, y: 0, width: 100, height: 100))
        let preview = SentryMaskingPreviewView(redactOptions: TestRedactOptions())
        superview.addSubview(preview)

        // -- Act --
        superview.frame.size = .init(width: 200, height: 200)
        superview.layoutIfNeeded()

        // -- Assert --
        XCTAssertEqual(preview.frame.size, superview.bounds.size)
    }
    
    func testDontShowMaskPreviewForRelese() throws {
        let sysctl = TestSysctl()
        sysctl.internalIsBeingTraced = false
        SentryDependencyContainer.sharedInstance().sysctlWrapper = sysctl
        let window = UIWindow()
        uiApplication.windows = [window]
        
        startSDK(sessionSampleRate: 0, errorSampleRate: 1)
        let sut = try getSut()
        sut.showMaskPreview(1)
        
        XCTAssertEqual(window.subviews.count, 0, "Mask preview should not appear in production")
    }

    func testMoveCurrentReplay_whenLastFileExistsWithoutCurrent_shouldBeRemoved() throws {
        // -- Arrange --
        startSDK(sessionSampleRate: 0, errorSampleRate: 1)
        let sut = try getSut()

        let replayFolder = try XCTUnwrap(sut.replayDirectory())
        try FileManager.default.createDirectory(atPath: replayFolder.path, withIntermediateDirectories: true)

        let currentReplayPath = replayFolder.appendingPathComponent("replay.current")
        // Cleanup stale files from previous tests
        if FileManager.default.fileExists(atPath: currentReplayPath.path) {
            try FileManager.default.removeItem(atPath: currentReplayPath.path)
        }

        let lastReplayPath = replayFolder.appendingPathComponent("replay.last")
        let lastData = Data("last".utf8)
        try lastData.write(to: lastReplayPath)

        // Validate pre-condition
        XCTAssertFalse(FileManager.default.fileExists(atPath: currentReplayPath.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: lastReplayPath.path))

        // -- Act --
        sut.moveCurrentReplay()

        // -- Assert --
        XCTAssertFalse(FileManager.default.fileExists(atPath: currentReplayPath.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: lastReplayPath.path))
    }

    func testMoveCurrentReplay_whenLastFileExistsWithCurrent_shouldBeReplaced() throws {
        // -- Arrange --
        startSDK(sessionSampleRate: 0, errorSampleRate: 1)
        let sut = try getSut()

        let replayFolder = try XCTUnwrap(sut.replayDirectory())
        try FileManager.default.createDirectory(atPath: replayFolder.path, withIntermediateDirectories: true)

        let currentReplayPath = replayFolder.appendingPathComponent("replay.current")
        let currentData = Data("current".utf8)
        try currentData.write(to: currentReplayPath)

        let lastReplayPath = replayFolder.appendingPathComponent("replay.last")
        let lastData = Data("last".utf8)
        try lastData.write(to: lastReplayPath)

        // Validate pre-condition
        XCTAssertTrue(FileManager.default.fileExists(atPath: currentReplayPath.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: lastReplayPath.path))

        // -- Act --
        sut.moveCurrentReplay()

        // -- Assert --
        XCTAssertFalse(FileManager.default.fileExists(atPath: currentReplayPath.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: lastReplayPath.path))

        let writtenLastData = try Data(contentsOf: lastReplayPath)
        XCTAssertEqual(writtenLastData, currentData)
    }

    func testQueuePriorities_processingQueueShouldHaveLowerPriorityThanWorkerQueue() throws {
        // -- Arrange --
        startSDK(sessionSampleRate: 1, errorSampleRate: 1)
        let sut = try getSut()

        // -- Act --
        let processingQueue = sut.replayProcessingQueue
        let assetWorkerQueue = sut.replayAssetWorkerQueue

        // -- Assert --
        XCTAssertEqual(assetWorkerQueue.queue.label, "io.sentry.session-replay.asset-worker")
        XCTAssertEqual(assetWorkerQueue.queue.qos.qosClass, .utility)

        XCTAssertEqual(processingQueue.queue.label, "io.sentry.session-replay.processing")
        XCTAssertEqual(processingQueue.queue.qos.qosClass, .utility)

        // The actual priorities are not relevant, we just need to check that the processing queue has a lower priority
        // than the asset worker queue and that both are lower than the default priority.
        XCTAssertLessThan(processingQueue.queue.qos.relativePriority, 0)
        XCTAssertLessThan(processingQueue.queue.qos.relativePriority, assetWorkerQueue.queue.qos.relativePriority)
    }

    /// This test ensures to not have memory leaks in the SentrySessionReplayIntegration, such as a strong reference cycle.
    /// For example, removing the weak reference for accessing self when adding the accepted event handler would leak memory and
    /// this test would start to fail when doing so.
    func testSessionReplayIntegration_DoesNotLeakMemory() throws {

        // -- Arrange --
        weak var weakSut: SentrySessionReplayIntegration?

        // Put into extra func so ARC deallocates the sut
        func allocateSutAndDealloc() throws {
            let options = Options()
            options.sessionReplay = SentryReplayOptions(sessionSampleRate: 1.0, onErrorSampleRate: 1.0)

            let instance = SentrySessionReplayIntegration(with: options, dependencies: SentryDependencyContainer.sharedInstance())
            instance?.uninstall()

            weakSut = instance
        }

        // --  Act --
        try allocateSutAndDealloc()

        // -- Assert --
        XCTAssertNil(weakSut, "SentrySessionReplayIntegration should be deallocated")
    }

    func testReplayIdAndSessionReplayCleared_whenMaxDurationReached() throws {
        // -- Arrange --
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        let sut = try getSut()
        let sessionReplay = try XCTUnwrap(sut.sessionReplay)

        var replayId: String?
        SentrySDKInternal.currentHub().configureScope { scope in
            replayId = scope.replayId
        }
        XCTAssertNotNil(replayId)

        // -- Act --
        // Advance time past the maximum duration (60 minutes)
        runLoopCapture()
        dateProvider.advance(by: 5)
        runLoopCapture()
        dateProvider.advance(by: 3_600)
        runLoopCapture()

        // -- Assert --
        XCTAssertFalse(sessionReplay.isRunning)
        SentrySDKInternal.currentHub().configureScope { scope in
            replayId = scope.replayId
        }
        XCTAssertNil(replayId)
        XCTAssertNil(sut.sessionReplay)
    }

    private func runLoopCapture() {
        observationBlock?(testObserver, .afterWaiting)
        observationBlock?(testObserver, .beforeWaiting)
    }

    func testReplayIdAndSessionReplayCleared_whenSessionEnds() throws {
        // -- Arrange --
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        let sut = try getSut()

        var replayId: String?
        SentrySDKInternal.currentHub().configureScope { scope in
            replayId = scope.replayId
        }
        XCTAssertNotNil(replayId)

        // -- Act --
        sut.sessionReplayEnded()

        // -- Assert --
        SentrySDKInternal.currentHub().configureScope { scope in
            replayId = scope.replayId
        }
        XCTAssertNil(replayId)
        XCTAssertNil(sut.sessionReplay)
    }

    func testReplayIdAndSessionReplayCleared_whenStopped() throws {
        // -- Arrange --
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        let sut = try getSut()

        var replayId: String?
        SentrySDKInternal.currentHub().configureScope { scope in
            replayId = scope.replayId
        }
        XCTAssertNotNil(replayId)

        // -- Act --
        sut.stop()

        // -- Assert --
        // The scope's replayId is the value serialized as `replay_id` onto captured events, so
        // clearing it ensures events captured after stop() are not linked to the stopped replay.
        var serializedReplayId: Any?
        SentrySDKInternal.currentHub().configureScope { scope in
            replayId = scope.replayId
            serializedReplayId = scope.serialize()["replay_id"]
        }
        XCTAssertNil(replayId)
        XCTAssertNil(serializedReplayId)
        XCTAssertNil(sut.sessionReplay)
    }

    func testSessionReplayEnded_whenReplayIdIsCleared_shouldClearSessionReplayFirst() throws {
        // -- Arrange --
        startSDK(sessionSampleRate: 1, errorSampleRate: 0)
        let sut = try getSut()
        let scope = ReplayIdClearObservingScope()
        scope.replayId = SentryId().sentryIdString
        let client = SentryClient(options: try XCTUnwrap(SentrySDK.startOption))
        SentrySDKInternal.setCurrentHub(SentryHubInternal(client: client, andScope: scope))

        var sessionReplayWasCleared = false
        scope.onReplayIdCleared = {
            sessionReplayWasCleared = sut.sessionReplay == nil
        }

        // -- Act --
        sut.sessionReplayEnded()

        // -- Assert --
        XCTAssertTrue(sessionReplayWasCleared)
    }

    private func createLastSessionReplay(
        writeSessionInfo: Bool = true,
        errorSampleRate: Double = 1,
        frameTimestamps: [Int] = Array(5...9),
        replayType: SentryReplayType? = nil,
        crashSafeReplayType: SentryReplayType? = nil
    ) throws {
        let replayFolder = replayFolder()
        let jsonPath = replayFolder + "/replay.current"
        var sessionFolder = UUID().uuidString
        var info: [String: Any] = ["replayId": SentryId().sentryIdString,
                                   "path": sessionFolder,
                                   "errorSampleRate": errorSampleRate]
        if let replayType {
            info["replayType"] = replayType.toString()
        }
        let data = SentrySerializationSwift.data(withJSONObject: info)
        
        try FileManager.default.createDirectory(atPath: replayFolder, withIntermediateDirectories: true)
        
        try data?.write(to: URL(fileURLWithPath: jsonPath))
        
        sessionFolder = "\(replayFolder)/\(sessionFolder)"
        try FileManager.default.createDirectory(atPath: sessionFolder, withIntermediateDirectories: true)
                       
        for i in frameTimestamps {
            let image = UIImage.add.jpegData(compressionQuality: 1)
            try image?.write(to: URL(fileURLWithPath: "\(sessionFolder)/\(i).png") )
        }
        
        if writeSessionInfo || crashSafeReplayType != nil {
            sentrySessionReplaySync_start(
                "\(sessionFolder)/crashInfo",
                crashSafeReplayType?.crashReplayType ?? 0
            )
            if writeSessionInfo {
                sentrySessionReplaySync_updateInfo(1, Double(4))
            }
            writeReplayCheckpointFromCrashCallback()
            if crashSafeReplayType == nil {
                let crashInfoURL = URL(fileURLWithPath: "\(sessionFolder)/crashInfo")
                let legacySize = MemoryLayout<UInt32>.size + MemoryLayout<Double>.size
                try Data(Data(contentsOf: crashInfoURL).prefix(legacySize)).write(to: crashInfoURL)
            }
        }
    }

    private func captureCrashReplay(expectCapture: Bool = true) throws -> (
        crash: Event,
        replay: (replay: SentryReplayEvent, recording: SentryReplayRecording, video: URL)?
    ) {
        let client = SentryClient(options: try XCTUnwrap(SentrySDK.startOption))
        let hub = TestHub(client: client, andScope: Scope())
        SentrySDKInternal.setCurrentHub(hub)
        let replayCapture = expectation(description: "Replay capture")
        replayCapture.isInverted = !expectCapture
        hub.onReplayCapture = {
            replayCapture.fulfill()
        }

        let crash = Event(error: NSError(domain: "Error", code: 1))
        crash.context = [:]
        crash.isFatalEvent = true
        globalEventProcessor.reportAccepted(crash)

        wait(for: [replayCapture], timeout: expectCapture ? 10 : 1)
        return (crash, hub.capturedReplayRecordingVideo.first)
    }
    
    private func replayFolder() -> String {
        let options = Options()
        options.dsn = "https://user@test.com/test"
        options.cacheDirectoryPath = FileManager.default.temporaryDirectory.path
        return options.cacheDirectoryPath + "/io.sentry/\(options.parsedDsn?.getHash() ?? "")/replay"
    }

    private func currentReplayInfo() throws -> [String: Any] {
        let data = try Data(contentsOf: URL(fileURLWithPath: replayFolder() + "/replay.current"))
        return try XCTUnwrap(SentrySerialization.deserializeDictionary(fromJsonData: data) as? [String: Any])
    }

    /// V9 persists the checkpoint from `SentryCrashC.onCrash`; V10 goes through KSCrash
    /// `didWriteReport` instead of calling `writeInfo` directly.
    private func writeReplayCheckpointFromCrashCallback() {
        sentrykscrash_test_invokeDidWriteReport(true, false, false, 1)
    }
}

private final class ReplayIdClearObservingScope: Scope {
    var onReplayIdCleared: (() -> Void)?

    override var replayId: String? {
        didSet {
            if replayId == nil {
                onReplayIdCleared?()
            }
        }
    }
}

#endif
