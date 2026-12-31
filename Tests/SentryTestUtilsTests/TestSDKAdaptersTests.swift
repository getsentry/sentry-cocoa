@_spi(Private) @testable import Sentry
@_spi(Private) @testable import SentryTestUtils
import _SentryPrivate
import XCTest

// Only exercise interoperability risks here; SDK behavior is covered by the main suites.
final class TestSDKAdaptersTests: XCTestCase {
    override func tearDown() {
        // swiftlint:disable:next avoid_clear_test_state - These adapter tests mutate global SDK state.
        clearTestState()
        super.tearDown()
    }

    func testClientAccessors_whenUsingOriginalAPI_shouldPreserveInjectedObjects() throws {
        // -- Arrange --
        let options = Options.noIntegrations()
        options.dsn = TestConstants.dsnForTestCase(type: Self.self, testName: #function)
        let client = try XCTUnwrap(TestClient(options: options))
        let container = SentryDependencyContainer.sharedInstance()
        let fileManager = try TestFileManager(options: options, dateProvider: container.dateProvider, dispatchQueueWrapper: TestSentryDispatchQueueWrapper())
        let replacementOptions = Options.noIntegrations()

        // -- Act --
        client.fileManager = fileManager
        client.options = replacementOptions

        // -- Assert --
        XCTAssertIdentical(client.fileManager, fileManager)
        XCTAssertIdentical(client.options, replacementOptions)
    }

    func testScopeAccessors_whenUsingOriginalAPI_shouldPreservePropagationContext() {
        // -- Arrange --
        let scope = Scope()
        let context = SentryPropagationContext()

        // -- Act --
        // Initializer expressions must also resolve without an ambiguous ObjC property overload.
        scope.propagationContext = SentryPropagationContext(traceId: context.traceId, spanId: context.spanId)
        let traceId = scope.propagationContext.traceId
        scope.propagationContext = context

        // -- Assert --
        XCTAssertEqual(traceId, context.traceId)
        XCTAssertIdentical(scope.propagationContext, context)
        XCTAssertEqual(scope.propagationContext.traceId, scope.propagationContextTraceId)
    }

    func testTracingAccessors_whenUsingOriginalAPI_shouldPreserveTypedValues() {
        // -- Arrange --
        let context = TransactionContext(name: "test", nameSource: .custom, operation: "test", origin: "manual")
        let tracer = SentryTracer(transactionContext: context, hub: nil)

        // -- Act --
        tracer.setMeasurement(name: "duration", value: 12, unit: MeasurementUnitDuration.millisecond)
        let measurements: [String: SentryMeasurementValue] = tracer.measurements
        let nameSource: SentryTransactionNameSource = context.nameSource

        // -- Assert --
        XCTAssertEqual(nameSource, .custom)
        XCTAssertEqual(measurements["duration"]?.value, 12)
        XCTAssertEqual(measurements["duration"]?.unit?.unit, "millisecond")
    }

    func testHubSession_whenUsingOriginalAPI_shouldPreserveSessionAndNil() {
        // -- Arrange --
        let hub = SentryHubInternal(client: nil, andScope: Scope())
        let session = SentrySession(releaseName: "test", distinctId: "user")

        // -- Act --
        hub.session = session

        // -- Assert --
        XCTAssertIdentical(hub.session, session)
        hub.session = nil
        XCTAssertNil(hub.session)
    }

    func testDSN_whenUsingTestIdentifier_shouldNotRequireAutomaticEncoding() throws {
        // -- Arrange --
        let dsn = TestConstants.dsnForTestCase(type: Self.self, testName: #function)

        // -- Act --
        // Older Foundation versions reject invalid URL characters instead of encoding them.
        if #available(macOS 14.0, iOS 17.0, tvOS 17.0, watchOS 10.0, *) {
            let url = URL(string: dsn, encodingInvalidCharacters: false)

            // -- Assert --
            XCTAssertNotNil(url)
        }
        XCTAssertNoThrow(try SentryDsn(string: dsn))
    }

    func testSDKAccessors_whenUsingOriginalAPI_shouldPreserveOptionsAndEnvelopeDispatch() throws {
        // -- Arrange --
        let options = Options.noIntegrations()
        options.dsn = TestConstants.dsnForTestCase(type: Self.self, testName: #function)
        let client = try XCTUnwrap(TestClient(options: options))
        SentrySDKInternal.setCurrentHub(TestHub(client: client, andScope: Scope()))
        let envelope = SentryEnvelope(event: Event())

        // -- Act --
        SentrySDKInternal.setStart(with: options)
        SentrySDKInternal.capture(envelope)
        SentrySDKInternal.store(envelope)

        // -- Assert --
        XCTAssertIdentical(SentrySDKInternal.options, options)
        XCTAssertEqual(client.captureEnvelopeInvocations.count, 1)
        XCTAssertEqual(client.storedEnvelopeInvocations.count, 1)
        SentrySDKInternal.setStart(with: nil)
        XCTAssertNil(SentrySDKInternal.options)
    }

    func testEnvelopeRateLimit_whenRateLimited_shouldForwardTypedDelegateCallback() throws {
        // -- Arrange --
        let limits = SentryDependencyContainer.sharedInstance().rateLimits
        let url = try XCTUnwrap(URL(string: "https://example.invalid"))
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: ["Retry-After": "60"]))
        limits.update(response)
        let limiter = EnvelopeRateLimit(rateLimits: limits)
        let delegate = TestEnvelopeRateLimitDelegate()
        limiter.setDelegate(delegate)
        let item = SentryEnvelopeItem(event: Event())
        let envelope = SentryEnvelope(id: nil, singleItem: item)

        // -- Act --
        let result = limiter.removeRateLimitedItems(envelope)

        // -- Assert --
        XCTAssertTrue(result.items.isEmpty)
        XCTAssertEqual(delegate.envelopeItemsDropped.invocations, [.error])
        XCTAssertIdentical(delegate.droppedItems.first, item)
    }

    func testEnvelopeDelegate_whenBridgeReceivesInvalidValues_shouldReportFailure() {
        // -- Arrange --
        let delegate = TestEnvelopeRateLimitDelegate()
        let item = SentryEnvelopeItem(event: Event())

        // -- Act --
        XCTExpectFailure("The erased bridge must reject invalid items") {
            delegate.wrapper_envelopeItemDropped(NSObject(), withCategory: SentryDataCategory.error.rawValue)
        }
        XCTExpectFailure("The erased bridge must reject invalid categories") {
            delegate.wrapper_envelopeItemDropped(item, withCategory: UInt.max)
        }

        // -- Assert --
        XCTAssertTrue(delegate.droppedItems.invocations.isEmpty)
        XCTAssertTrue(delegate.envelopeItemsDropped.invocations.isEmpty)
    }

    func testHttpTransport_whenCreatedThroughAdapter_shouldUseInjectedDependencies() throws {
        // -- Arrange --
        let options = Options.noIntegrations()
        options.dsn = TestConstants.dsnForTestCase(type: Self.self, testName: #function)
        let container = SentryDependencyContainer.sharedInstance()
        let queue = TestSentryDispatchQueueWrapper()
        queue.dispatchAsyncExecutesBlock = false
        let fileManager = try TestFileManager(options: options, dateProvider: container.dateProvider, dispatchQueueWrapper: queue)
        let requests = UnavailableRequestManager()
        let reachability = container.reachability
        reachability.skipRegisteringActualCallbacks = true

        // -- Act --
        let transport = SentryHttpTransportWrapper.make(
            dsn: try XCTUnwrap(options.parsedDsn),
            sendClientReports: false,
            cachedEnvelopeSendDelay: 0,
            dateProvider: container.dateProvider,
            fileManager: fileManager,
            requestManager: requests,
            requestBuilder: SentryNSURLRequestBuilder(),
            rateLimits: container.rateLimits,
            envelopeRateLimit: EnvelopeRateLimit(rateLimits: container.rateLimits),
            dispatchQueueWrapper: queue,
            reachability: reachability
        )

        // -- Assert --
        XCTAssertTrue(type(of: transport) == SentryHttpTransportWrapper.httpTransportClass())
        XCTAssertIdentical(Dynamic(transport).requestManager.asObject as? UnavailableRequestManager, requests)
        XCTAssertIdentical(Dynamic(transport).fileManager.asObject as? SentryFileManager, fileManager)
        XCTAssertIdentical(Dynamic(transport).dispatchQueue.asObject as? SentryDispatchQueueWrapper, queue)
    }

    func testFatalEventWithSession_whenOverridden_shouldDispatchThroughWrapper() throws {
        // -- Arrange --
        let options = Options.noIntegrations()
        options.dsn = TestConstants.dsnForTestCase(type: Self.self, testName: #function)
        let client = try XCTUnwrap(SessionCaptureClient(options: options))
        let event = Event()
        let session = SentrySession(releaseName: "test", distinctId: "user")
        let scope = Scope()

        // -- Act --
        let eventId = client.captureFatalEvent(event, with: session, with: scope)

        // -- Assert --
        XCTAssertEqual(eventId, event.eventId)
        XCTAssertEqual(client.captureFatalEventWithSessionInvocations.count, 1)
        let invocation = try XCTUnwrap(client.captureFatalEventWithSessionInvocations.first)
        XCTAssertIdentical(invocation.event, event)
        XCTAssertIdentical(invocation.session, session)
        XCTAssertIdentical(invocation.scope, scope)
    }

    func testReplayCapture_whenCalledThroughHub_shouldCallSwiftOverride() throws {
        // -- Arrange --
        let options = Options.noIntegrations()
        options.dsn = TestConstants.dsnForTestCase(type: Self.self, testName: #function)
        let client = try XCTUnwrap(ReplayCaptureClient(options: options))
        let scope = Scope()
        let hub = SentryHubInternal(client: client, andScope: scope)
        let event = SentryReplayEvent(eventId: SentryId(), replayStartTimestamp: Date(), replayType: .session, segmentId: 1)
        let recording = SentryReplayRecording(segmentId: 1, size: 200, start: Date(), duration: 1_000, frameCount: 1, frameRate: 1, height: 100, width: 100, extraEvents: [])
        let video = URL(fileURLWithPath: "/unused-test-video.mp4")

        // -- Act --
        hub.captureReplayEvent(event, replayRecording: recording, video: video)

        // -- Assert --
        XCTAssertIdentical(client.event, event)
        XCTAssertIdentical(client.recording, recording)
        XCTAssertEqual(client.video, video)
        XCTAssertIdentical(client.scope, scope)
    }

    func testReplayCapture_whenNotOverridden_shouldUseClientImplementation() throws {
        // -- Arrange --
        let options = Options.noIntegrations()
        options.dsn = TestConstants.dsnForTestCase(type: Self.self, testName: #function)
        var preparedEvent: Event?
        let globalEventProcessor = SentryGlobalEventProcessor()
        globalEventProcessor.add { event in
            preparedEvent = event
            return nil
        }
        let previousEventProcessor = SentryDependencyContainer.sharedInstance().globalEventProcessor
        SentryDependencyContainer.sharedInstance().globalEventProcessor = globalEventProcessor
        defer { SentryDependencyContainer.sharedInstance().globalEventProcessor = previousEventProcessor }
        let client = try XCTUnwrap(TestClient(options: options))
        let event = SentryReplayEvent(eventId: SentryId(), replayStartTimestamp: Date(), replayType: .session, segmentId: 1)
        let recording = SentryReplayRecording(segmentId: 1, size: 200, start: Date(), duration: 1_000, frameCount: 1, frameRate: 1, height: 100, width: 100, extraEvents: [])

        // -- Act --
        client.capture(event, replayRecording: recording, video: URL(fileURLWithPath: "/unused-test-video.mp4"), with: Scope())

        // -- Assert --
        XCTAssertIdentical(preparedEvent, event)
    }

    func testSessionDelegate_whenCapturingError_shouldCallSwiftOverride() throws {
        // -- Arrange --
        let options = Options.noIntegrations()
        options.dsn = TestConstants.dsnForTestCase(type: Self.self, testName: #function)
        let client = try XCTUnwrap(TestClient(options: options))
        let delegate = SessionDelegate()
        client.sessionDelegate = delegate

        // -- Act --
        _ = client.capture(error: NSError(domain: "test", code: -1), scope: Scope())

        // -- Assert --
        XCTAssertEqual(delegate.invocations, 1)
        XCTAssertIdentical(client.sessionDelegate as? SessionDelegate, delegate)
    }

    #if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
    func testSpanInitializer_whenImported_shouldPreserveContextAndFrameTracker() {
        // -- Arrange --
        let context = SpanContext(operation: "test")
        let framesTracker = SentryDependencyContainer.sharedInstance().framesTracker

        // -- Act --
        let span = SentrySpanInternal(context: context, framesTracker: framesTracker)
        let tracer = SentryTracer(context: context, framesTracker: nil)
        let subclass = ImportedSpan(context: context, framesTracker: nil)

        // -- Assert --
        XCTAssertEqual(span.traceId, context.traceId)
        XCTAssertEqual(span.spanId, context.spanId)
        XCTAssertEqual(span.operation, "test")
        XCTAssertIdentical(span.value(forKey: "framesTracker") as? SentryFramesTracker, framesTracker)
        XCTAssertEqual(tracer.traceId, context.traceId)
        XCTAssertNil(tracer.value(forKey: "framesTracker"))
        XCTAssertEqual(subclass.traceId, context.traceId)
    }

    // Swift subclasses must not inherit two names for the same Objective-C initializer.
    private final class ImportedSpan: SentrySpanInternal {}
    #endif

    private final class UnavailableRequestManager: NSObject, RequestManager {
        let isReady = false

        func add(_ request: URLRequest, completionHandler: SentryRequestOperationFinished?) {
            XCTFail("The adapter test must not send network requests")
        }
    }

    private final class SessionDelegate: NSObject, SentrySessionDelegate {
        var invocations = 0

        func incrementSessionErrors() -> SentrySession? {
            invocations += 1
            return SentrySession(releaseName: "test", distinctId: "user")
        }
    }

    private final class ReplayCaptureClient: TestClient {
        var event: SentryReplayEvent?
        var recording: SentryReplayRecording?
        var video: URL?
        var scope: Scope?

        override func capture(_ replayEvent: SentryReplayEvent, replayRecording: SentryReplayRecording, video videoURL: URL, with scope: Scope) {
            self.event = replayEvent
            self.recording = replayRecording
            self.video = videoURL
            self.scope = scope
        }
    }

    private final class SessionCaptureClient: TestClient {
        override func captureFatalEvent(_ event: Event, with session: SentrySession, with scope: Scope) -> SentryId {
            _ = super.captureFatalEvent(event, with: session, with: scope)
            return event.eventId
        }
    }
}
