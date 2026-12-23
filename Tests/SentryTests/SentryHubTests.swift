@_spi(Private) import SentryTestUtils
#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import _SentryPrivate
import XCTest

// swiftlint:disable file_length
class SentryHubTests: XCTestCase {
    
    private static let dsnAsString = TestConstants.dsnAsString(username: "SentryHubTests")
    
    private class Fixture {
        let options: Options
        let error = NSError(domain: "", code: 0, userInfo: [NSLocalizedDescriptionKey: "Object does not exist"])
        let exception = NSException(name: NSExceptionName("My Custom exception"), reason: "User wants to crash", userInfo: nil)
        lazy var client = TestClient(options: options)!
        let crumb = Breadcrumb(level: .error, category: "default")
        let scope = Scope()
        let message = "some message"
        let event: Event
        let currentDateProvider = TestCurrentDateProvider()
        let crashReporterState = TestSentryCrashReporterState()
        let scopeContextEnricher = TestSentryScopeContextEnricher()
        let fileManager: SentryFileManager
        let crashedSession: SentrySession
        let abnormalSession: SentrySession
        let transactionName = "Some Transaction"
        let transactionOperation = "Some Operation"
        let traceOrigin = "auto"
        let random = TestRandom(value: 0.5)
        let queue = DispatchQueue(label: "SentryHubTests", qos: .utility, attributes: [.concurrent])
        let dispatchQueueWrapper = TestSentryDispatchQueueWrapper()

        init() throws {
            options = Options()
            options.dsn = SentryHubTests.dsnAsString
            
            scope.addBreadcrumb(crumb)
            
            event = Event()
            event.message = SentryMessage(formatted: message)
            
            fileManager = try XCTUnwrap(TestFileManager(
                options: options,
                dateProvider: currentDateProvider,
                dispatchQueueWrapper: TestSentryDispatchQueueWrapper()
            ))

            SentryDependencyContainer.sharedInstance().dateProvider = currentDateProvider
            SentryDependencyContainer.sharedInstance().random = random

            crashedSession = SentrySession(releaseName: "1.0.0", distinctId: "")
            crashedSession.endCrashed(withTimestamp: currentDateProvider.date())
            crashedSession.environment = options.environment
            
            abnormalSession = SentrySession(releaseName: "1.0.0", distinctId: "")
            abnormalSession.endAbnormal(withTimestamp: currentDateProvider.date())
            abnormalSession.environment = options.environment
        }
        
        func getSut(withMaxBreadcrumbs maxBreadcrumbs: UInt = 100) -> SentryHubInternal {
            options.maxBreadcrumbs = maxBreadcrumbs
            return getSut(options)
        }
        
        func getSut(_ options: Options, _ scope: Scope? = nil) -> SentryHubInternal {
            let hub = SentryHubInternal(client: client, andScope: scope, activeCrashReporterState: crashReporterState, scopeContextEnricher: scopeContextEnricher, andDispatchQueue: dispatchQueueWrapper)
            hub.bindClient(client)
            return hub
        }
    }

    private class TestSessionListener: NSObject, SentrySessionListener {
        let startedSessions = Invocations<SentrySession>()
        let endedSessions = Invocations<SentrySession>()

        func sentrySessionStarted(session: SentrySession) {
            startedSessions.record(session)
        }

        func sentrySessionEnded(session: SentrySession) {
            endedSessions.record(session)
        }
    }
    
    private var fixture: Fixture!
    private lazy var sut = fixture.getSut()
    
    override func setUpWithError() throws {
        try super.setUpWithError()
        fixture = try Fixture()
        fixture.fileManager.deleteCurrentSession()
        fixture.fileManager.deleteCrashedSession()
        fixture.fileManager.deleteAbnormalSession()
        fixture.fileManager.deleteAppState()
        fixture.fileManager.deleteTimestampLastInForeground()
        fixture.fileManager.deleteAllEnvelopes()
    }
    
    override func tearDown() {
        super.tearDown()
        fixture.fileManager.deleteCurrentSession()
        fixture.fileManager.deleteCrashedSession()
        fixture.fileManager.deleteAbnormalSession()
        fixture.fileManager.deleteAppState()
        fixture.fileManager.deleteTimestampLastInForeground()
        fixture.fileManager.deleteAllEnvelopes()
        // swiftlint:disable:next avoid_clear_test_state - just disabled to allow adding the SwiftLint rule. Please double check if you can remove this when touching this.
        clearTestState()
    }
    
    func testCaptureErrorWithRealDSN() {
        let sentryOption = Options()
        sentryOption.dsn = "https://6cc9bae94def43cab8444a99e0031c28@o447951.ingest.sentry.io/5428557"
                
        let scope = Scope()
        let sentryHub = SentryHubInternal(client: SentryClientInternal(options: sentryOption), andScope: scope)

        let error = NSError(domain: "Test.CaptureErrorWithRealDSN", code: 12)
        sentryHub.capture(error: error)
    }
    
    func testBeforeBreadcrumbWithoutCallbackStoresBreadcrumb() {
        let hub = fixture.getSut()
        
        let crumb = Breadcrumb(
            level: .error,
            category: "default")
        hub.add(crumb)
        let scope = hub.scope
        let scopeBreadcrumbs = scope.serialize()["breadcrumbs"]
        XCTAssertNotNil(scopeBreadcrumbs)
    }
    
    func testBeforeBreadcrumbWithCallbackReturningNullDropsBreadcrumb() {
        let options = fixture.options
        options.beforeBreadcrumb = { _ in return nil }
        
        sut = fixture.getSut(options, nil)
        
        let crumb = Breadcrumb(
            level: .error,
            category: "default")
        sut.add(crumb)
        let scopeBreadcrumbs = sut.scope.serialize()["breadcrumbs"]
        XCTAssertNil(scopeBreadcrumbs)
    }
    
    func testBreadcrumbLimitThroughOptionsUsingHubAddBreadcrumb() {
        let hub = fixture.getSut(withMaxBreadcrumbs: 10)
        
        for _ in 0...10 {
            let crumb = Breadcrumb(
                level: .error,
                category: "default")
            hub.add(crumb)
        }
        
        assert(withScopeBreadcrumbsCount: 10, with: hub)
    }
    
    func testBreadcrumbLimitThroughOptionsUsingConfigureScope() {
        let hub = fixture.getSut(withMaxBreadcrumbs: 10)
        
        for _ in 0...10 {
            addBreadcrumbThroughConfigureScope(hub)
        }
        
        assert(withScopeBreadcrumbsCount: 10, with: hub)
    }
    
    func testBreadcrumbCapLimit() {
        let hub = fixture.getSut()
        
        for _ in 0...100 {
            addBreadcrumbThroughConfigureScope(hub)
        }
        
        assert(withScopeBreadcrumbsCount: 100, with: hub)
    }

    func testAddFeatureFlag_mutatesHubScope() throws {
        let scope = Scope()
        let hub = SentryHub(client: SentryClient(helper: fixture.client), andScope: scope)

        hub.addFeatureFlag(name: "checkout", result: true)

        let values = try featureFlagValues(from: scope)
        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(values.element(at: 0)?["flag"] as? String, "checkout")
        XCTAssertEqual(values.element(at: 0)?["result"] as? Bool, true)
    }

    func testFeatureFlagCapLimit_withDefaultMaxFeatureFlags() throws {
        let hub = fixture.getSut(fixture.options)

        for index in 0...100 {
            hub.scope.addFeatureFlag(name: "flag-\(index)", result: true)
        }

        let values = try featureFlagValues(from: hub.scope)
        XCTAssertEqual(values.count, 100)
        XCTAssertEqual(values.element(at: 0)?["flag"] as? String, "flag-1")
    }

    func testFeatureFlagOverDefaultLimit_whenMaxFeatureFlagsRaised() throws {
        let options = fixture.options
        options.maxFeatureFlags = 200
        let hub = fixture.getSut(options)

        for index in 0..<200 {
            hub.scope.addFeatureFlag(name: "flag-\(index)", result: true)
        }

        let values = try featureFlagValues(from: hub.scope)
        XCTAssertEqual(values.count, 200)
        XCTAssertEqual(values.element(at: 0)?["flag"] as? String, "flag-0")
    }

    func testBreadcrumbOverDefaultLimit() {
        let hub = fixture.getSut(withMaxBreadcrumbs: 200)
        
        for _ in 0...200 {
            addBreadcrumbThroughConfigureScope(hub)
        }
        
        assert(withScopeBreadcrumbsCount: 200, with: hub)
    }
    
    func testAddBreadcrumb_WithCallbackReturnsNil() {
        let options = fixture.options
        options.beforeBreadcrumb = { _ in
            return nil
        }
        let hub = fixture.getSut(options)
        
        hub.add(fixture.crumb)
        
        XCTAssertNil(hub.scope.serialize()["breadcrumbs"])
    }
    
    func testScopeEnriched_WithInitializer() {
        let hub = SentryHubInternal(client: nil, andScope: Scope())
        XCTAssertFalse(hub.scope.contextDictionary.allValues.isEmpty)
        XCTAssertNotNil(hub.scope.contextDictionary["os"])
        XCTAssertNotNil(hub.scope.contextDictionary["device"])
        XCTAssertNotNil(hub.scope.contextDictionary["app"])
    }

    func testScopeNotEnriched_WhenScopeIsNil() {
        _ = fixture.getSut()
        XCTAssertFalse(fixture.scopeContextEnricher.enrichScopeCalled)
    }

    func testScopeEnriched_WhenCreatingDefaultScope() {
        let hub = SentryHubInternal(client: nil, andScope: nil)

        let scope = hub.scope
        XCTAssertFalse(scope.contextDictionary.allValues.isEmpty)
        XCTAssertNotNil(scope.contextDictionary["os"])
        XCTAssertNotNil(scope.contextDictionary["device"])
        XCTAssertNotNil(scope.contextDictionary["app"])
    }
    
    func testAddBreadcrumb_WithCallbackModifies() {
        let crumbMessage = "modified"
        let options = fixture.options
        options.beforeBreadcrumb = { crumb in
            crumb.message = crumbMessage
            return crumb
        }
        let hub = fixture.getSut(options)
        
        hub.add(fixture.crumb)
        
        let scopeBreadcrumbs = hub.scope.serialize()["breadcrumbs"] as? [[String: Any]]
        XCTAssertNotNil(scopeBreadcrumbs)
        XCTAssertEqual(1, scopeBreadcrumbs?.count)
        XCTAssertEqual(crumbMessage, scopeBreadcrumbs?.first?["message"] as? String)
    }

    // MARK: - beforeBreadcrumbWithHint

    @available(*, deprecated, message: "Testing deprecated beforeBreadcrumbWithHint API")
    func testBeforeBreadcrumbWithHint_shouldReceiveHint() {
        // -- Arrange --
        var receivedHint: Hint?
        let options = fixture.options
        options.beforeBreadcrumbWithHint = { crumb, hint in
            receivedHint = hint
            return crumb
        }
        let hub = fixture.getSut(options)

        // -- Act --
        hub.add(fixture.crumb)

        // -- Assert --
        XCTAssertNotNil(receivedHint)
        XCTAssertNotNil(hub.scope.serialize()["breadcrumbs"])
    }

    @available(*, deprecated, message: "Testing deprecated beforeBreadcrumbWithHint API")
    func testBeforeBreadcrumbWithHint_shouldTakePrecedenceOverBeforeBreadcrumb() {
        // -- Arrange --
        var beforeBreadcrumbCalled = false
        var beforeBreadcrumbWithHintCalled = false
        let options = fixture.options
        options.beforeBreadcrumb = { crumb in
            beforeBreadcrumbCalled = true
            return crumb
        }
        options.beforeBreadcrumbWithHint = { crumb, _ in
            beforeBreadcrumbWithHintCalled = true
            return crumb
        }
        let hub = fixture.getSut(options)

        // -- Act --
        hub.add(fixture.crumb)

        // -- Assert --
        XCTAssertTrue(beforeBreadcrumbWithHintCalled)
        XCTAssertFalse(beforeBreadcrumbCalled)
    }

    @available(*, deprecated, message: "Testing deprecated beforeBreadcrumbWithHint API")
    func testBeforeBreadcrumbWithHint_whenReturnsNil_shouldDropBreadcrumb() {
        // -- Arrange --
        let options = fixture.options
        options.beforeBreadcrumbWithHint = { _, _ in nil }
        let hub = fixture.getSut(options)

        // -- Act --
        hub.add(fixture.crumb)

        // -- Assert --
        XCTAssertNil(hub.scope.serialize()["breadcrumbs"])
    }

    func testBeforeBreadcrumb_whenWithHintIsNil_shouldFallBack() {
        // -- Arrange --
        var beforeBreadcrumbCalled = false
        let options = fixture.options
        options.beforeBreadcrumb = { crumb in
            beforeBreadcrumbCalled = true
            return crumb
        }
        let hub = fixture.getSut(options)

        // -- Act --
        hub.add(fixture.crumb)

        // -- Assert --
        XCTAssertTrue(beforeBreadcrumbCalled)
        XCTAssertNotNil(hub.scope.serialize()["breadcrumbs"])
    }

    func testAddUserToTheScope() throws {
        let client = SentryClientInternal(
            options: fixture.options,
            fileManager: fixture.fileManager
        )
        let hub = SentryHubInternal(client: client, andScope: Scope())
        
        let user = User()
        user.userId = "123"
        hub.setUser(user)
        
        let scopeSerialized = hub.scope.serialize()
        let scopeUser = scopeSerialized["user"] as? [String: Any?]
        let scopeUserId = scopeUser?["id"] as? String
        
        XCTAssertEqual(scopeUserId, "123")
    }
    
    func testCaptureEventWithScope() {
        fixture.getSut().capture(event: fixture.event, scope: fixture.scope)
        
        XCTAssertEqual(1, fixture.client.captureEventWithScopeInvocations.count)
        if let eventArguments = fixture.client.captureEventWithScopeInvocations.first {
            XCTAssertEqual(fixture.event.eventId, eventArguments.event.eventId)
            XCTAssertEqual(fixture.scope, eventArguments.scope)
        }
    }
    
    func testCaptureEventWithoutScope() {
        fixture.getSut(fixture.options, fixture.scope).capture(event: fixture.event)
        
        XCTAssertEqual(1, fixture.client.captureEventWithScopeInvocations.count)
        if let eventArguments = fixture.client.captureEventWithScopeInvocations.first {
            XCTAssertEqual(fixture.event.eventId, eventArguments.event.eventId)
            XCTAssertEqual(fixture.scope, eventArguments.scope)
        }
    }
    
    func testStartTransactionWithNameOperation() throws {
        let span = fixture.getSut().startTransaction(name: fixture.transactionName, operation: fixture.transactionOperation)
        let tracer = try XCTUnwrap(span as? SentryTracer)
        XCTAssertEqual(tracer.transactionContext.name, fixture.transactionName)
        XCTAssertEqual(span.operation, fixture.transactionOperation)
        XCTAssertEqual(SentryTransactionNameSource.custom, tracer.transactionContext.nameSource)
        XCTAssertEqual("manual", tracer.transactionContext.origin)
    }
    
    func testStartTransactionWithContext() throws {
        let span = fixture.getSut().startTransaction(transactionContext: TransactionContext(
            name: fixture.transactionName,
            operation: fixture.transactionOperation
        ))
        
        let tracer = try XCTUnwrap(span as? SentryTracer)
        XCTAssertEqual(tracer.transactionContext.name, fixture.transactionName)
        XCTAssertEqual(span.operation, fixture.transactionOperation)
        XCTAssertEqual("manual", tracer.transactionContext.origin)
    }
    
    func testStartTransactionWithNameSource() throws {
        let span = fixture.getSut().startTransaction(transactionContext: TransactionContext(
            name: fixture.transactionName,
            nameSource: .url,
            operation: fixture.transactionOperation,
            origin: fixture.traceOrigin
        ))
        
        let tracer = try XCTUnwrap(span as? SentryTracer)
        XCTAssertEqual(tracer.transactionContext.name, fixture.transactionName)
        XCTAssertEqual(tracer.transactionContext.nameSource, SentryTransactionNameSource.url)
        XCTAssertEqual(span.operation, fixture.transactionOperation)
        XCTAssertEqual(tracer.transactionContext.origin, fixture.traceOrigin)
    }
    
    func testStartTransactionWithContextSamplingContext() {
        var customSamplingContext: [String: Any]?
        
        let options = fixture.options
        options.tracesSampler = {(context: SamplingContext) -> NSNumber in
            customSamplingContext = context.customSamplingContext
            return 0
        }
        
        let span = fixture.getSut().startTransaction(transactionContext: TransactionContext(name: fixture.transactionName, operation: fixture.transactionOperation), customSamplingContext: ["customKey": "customValue"])
        
        let tracer = Dynamic(span)
        XCTAssertEqual(tracer.transactionContext.name, fixture.transactionName)
        XCTAssertEqual(customSamplingContext?["customKey"] as? String, "customValue")
        XCTAssertEqual(span.operation, fixture.transactionOperation)
    }
    
    func testStartTransaction_checkContextSampleRate_fromOptions() {
        let options = fixture.options
        options.tracesSampleRate = 0.49
        
        let span = fixture.getSut().startTransaction(transactionContext: TransactionContext(name: fixture.transactionName, operation: fixture.transactionOperation), customSamplingContext: ["customKey": "customValue"])
        let context = (span as? SentryTracer)?.transactionContext
        
        XCTAssertEqual(context?.sampleRate, 0.49)
    }
    
    func testStartTransaction_checkContextSampleRate_fromSampler() {
        let options = fixture.options
        options.tracesSampler = {  _ -> NSNumber in
            return NSNumber(value: 0.51)
        }
        
        let span = fixture.getSut().startTransaction(transactionContext: TransactionContext(name: fixture.transactionName, operation: fixture.transactionOperation), customSamplingContext: ["customKey": "customValue"])
        let context = (span as? SentryTracer)?.transactionContext
        
        XCTAssertEqual(context?.sampleRate, 0.51)
    }
    
    func testStartTransactionNotSamplingUsingSampleRate() {
        assertSampler(expected: .no) { options in
            options.tracesSampleRate = 0.49
        }
    }
    
    func testStartTransactionSamplingUsingSampleRate() {
        assertSampler(expected: .yes) { options in
            options.tracesSampleRate = 0.50
        }
    }
    
    func testStartTransactionSamplingUsingTracesSampler() {
        assertSampler(expected: .yes) { options in
            options.tracesSampler = { _ in return 0.51 }
        }
    }
    
    func testStartTransaction_WhenSampleRateAndSamplerNil() {
        assertSampler(expected: .no) { options in
            options.tracesSampleRate = nil
            options.tracesSampler = { _ in return nil }
        }
    }
    
    func testStartTransaction_WhenTracesSamplerOutOfRange_TooBig() {
        assertSampler(expected: .no) { options in
            options.tracesSampler = { _ in return 1.01 }
        }
    }
    
    func testStartTransaction_WhenTracesSamplersOutOfRange_TooSmall() {
        assertSampler(expected: .no) { options in
            options.tracesSampler = { _ in return -0.01 }
        }
        
        let hub = fixture.getSut()
        let span = hub.startTransaction(name: fixture.transactionName, operation: fixture.transactionOperation)
        XCTAssertEqual(span.sampled, .no)
    }
    
    func testCaptureTransaction_CapturesEventAsync() throws {
        let transaction = sut.startTransaction(transactionContext: TransactionContext(name: fixture.transactionName, operation: fixture.transactionOperation, sampled: .yes, sampleRate: nil, sampleRand: nil))

        let trans = Dynamic(transaction).toTransaction().asAnyObject
        sut.capture(try XCTUnwrap(trans as? Transaction), with: Scope())
        
        XCTAssertEqual(self.fixture.client.captureEventWithScopeInvocations.count, 1)
        XCTAssertEqual(self.fixture.dispatchQueueWrapper.dispatchAsyncInvocations.count, 1)
    }

    func testCaptureTransaction_withSampleRateRand_CapturesEventAsync() throws {
        let transaction = sut.startTransaction(
            transactionContext: TransactionContext(
                name: fixture.transactionName,
                operation: fixture.transactionOperation,
                sampled: .yes,
                sampleRate: 0.123456789,
                sampleRand: 0.987654321
            )
        )

        let trans = Dynamic(transaction).toTransaction().asAnyObject
        sut.capture(try XCTUnwrap(trans as? Transaction), with: Scope())
        
        XCTAssertEqual(self.fixture.client.captureEventWithScopeInvocations.count, 1)
        XCTAssertEqual(self.fixture.dispatchQueueWrapper.dispatchAsyncInvocations.count, 1)
    }

    func testCaptureSampledTransaction_DoesNotCaptureEvent() throws {
        let transaction = sut.startTransaction(transactionContext: TransactionContext(name: fixture.transactionName, operation: fixture.transactionOperation, sampled: .no, sampleRate: nil, sampleRand: nil))

        let trans = Dynamic(transaction).toTransaction().asAnyObject
        sut.capture(try XCTUnwrap(trans as? Transaction), with: Scope())
        
        XCTAssertEqual(self.fixture.client.captureEventWithScopeInvocations.count, 0)
    }
    
    func testCaptureSampledTransaction_withSampleRateRand_DoesNotCaptureEvent() throws {
        // Arrange
        let transaction = sut.startTransaction(
            transactionContext: TransactionContext(
                name: fixture.transactionName,
                operation: fixture.transactionOperation,
                sampled: .no,
                sampleRate: 0.123456789,
                sampleRand: 0.987654321
            )
        )
        // Act
        let trans = Dynamic(transaction).toTransaction().asAnyObject
        sut.capture(try XCTUnwrap(trans as? Transaction), with: Scope())
        
        // Assert
        XCTAssertEqual(self.fixture.client.captureEventWithScopeInvocations.count, 0)
    }
    
    func testFlush_withPendingTransactionCapture_waitsForCaptureBeforeFlushingClient() throws {
        // Arrange
        fixture.dispatchQueueWrapper.dispatchAsyncExecutesBlock = false
        let transaction = sut.startTransaction(transactionContext: TransactionContext(name: fixture.transactionName, operation: fixture.transactionOperation, sampled: .yes, sampleRate: nil, sampleRand: nil))
        let trans = Dynamic(transaction).toTransaction().asAnyObject
        sut.capture(try XCTUnwrap(trans as? Transaction), with: Scope())
        XCTAssertEqual(fixture.client.captureEventWithScopeInvocations.count, 0, "Precondition: capture must still be pending.")

        let captureQueue = DispatchQueue(label: "SentryHubTests.pendingTransactionCapture")
        captureQueue.asyncAfter(deadline: .now() + 0.2) {
            self.fixture.dispatchQueueWrapper.invokeLastDispatchAsync()
        }

        // Act
        sut.flush(timeout: 5.0)

        // Assert
        XCTAssertEqual(fixture.client.captureEventWithScopeInvocations.count, 1, "flush must wait for the pending transaction capture before returning.")
        XCTAssertEqual(fixture.client.flushInvocations.count, 1)
    }

    func testFlush_withPendingTransactionCaptureExceedingTimeout_flushesClientWithoutRemainingTimeout() throws {
        // Arrange
        fixture.dispatchQueueWrapper.dispatchAsyncExecutesBlock = false
        let transaction = sut.startTransaction(transactionContext: TransactionContext(name: fixture.transactionName, operation: fixture.transactionOperation, sampled: .yes, sampleRate: nil, sampleRand: nil))
        let trans = Dynamic(transaction).toTransaction().asAnyObject
        sut.capture(try XCTUnwrap(trans as? Transaction), with: Scope())

        // Act
        let expectation = expectation(description: "flush returns after the timeout")
        DispatchQueue.global().async {
            self.sut.flush(timeout: 0.1)
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 5.0)

        // Assert
        XCTAssertEqual(fixture.client.captureEventWithScopeInvocations.count, 0)
        XCTAssertEqual(fixture.client.flushInvocations.count, 1, "flush must still flush the client after the wait timed out.")
        XCTAssertEqual(fixture.client.flushInvocations.first, 0.0, "The whole timeout budget was spent waiting for the capture.")

        fixture.dispatchQueueWrapper.invokeLastDispatchAsync()
        XCTAssertEqual(fixture.client.captureEventWithScopeInvocations.count, 1)
    }

    func testFlush_withoutPendingTransactionCapture_flushesClientWithFullTimeout() {
        // Act
        sut.flush(timeout: 2.0)

        // Assert
        XCTAssertEqual(fixture.client.flushInvocations.count, 1)
        XCTAssertGreaterThan(fixture.client.flushInvocations.first ?? 0, 1.9, "flush must not spend the timeout budget when nothing is pending.")
    }

    func testFlush_afterTransactionCaptureRan_flushesClientWithFullTimeout() throws {
        // Arrange
        let transaction = sut.startTransaction(transactionContext: TransactionContext(name: fixture.transactionName, operation: fixture.transactionOperation, sampled: .yes, sampleRate: nil, sampleRand: nil))
        let trans = Dynamic(transaction).toTransaction().asAnyObject
        sut.capture(try XCTUnwrap(trans as? Transaction), with: Scope())
        XCTAssertEqual(fixture.client.captureEventWithScopeInvocations.count, 1)

        // Act
        sut.flush(timeout: 2.0)

        // Assert
        XCTAssertEqual(fixture.client.flushInvocations.count, 1)
        XCTAssertGreaterThan(fixture.client.flushInvocations.first ?? 0, 1.9, "A capture that already ran must not count as pending.")
    }

    func testClose_withPendingTransactionCapture_waitsForCaptureBeforeClosingClient() throws {
        // Arrange
        fixture.dispatchQueueWrapper.dispatchAsyncExecutesBlock = false
        let transaction = sut.startTransaction(transactionContext: TransactionContext(name: fixture.transactionName, operation: fixture.transactionOperation, sampled: .yes, sampleRate: nil, sampleRand: nil))
        let trans = Dynamic(transaction).toTransaction().asAnyObject
        sut.capture(try XCTUnwrap(trans as? Transaction), with: Scope())
        XCTAssertEqual(fixture.client.captureEventWithScopeInvocations.count, 0, "Precondition: capture must still be pending.")

        let captureQueue = DispatchQueue(label: "SentryHubTests.pendingTransactionCaptureOnClose")
        captureQueue.asyncAfter(deadline: .now() + 0.2) {
            self.fixture.dispatchQueueWrapper.invokeLastDispatchAsync()
        }

        // Act
        sut.close()

        // Assert
        XCTAssertEqual(fixture.client.captureEventWithScopeInvocations.count, 1, "close must wait for the pending transaction capture before closing the client, because a closed client drops captures.")
        XCTAssertEqual(fixture.client.flushInvocations.count, 1)
        XCTAssertLessThan(fixture.client.flushInvocations.first ?? .infinity, fixture.options.shutdownTimeInterval, "The time spent waiting counts against the shutdownTimeInterval.")
    }

    func testClose_withPendingTransactionCaptureExceedingTimeout_closesClientWithoutRemainingTimeout() throws {
        // Arrange
        fixture.options.shutdownTimeInterval = 0.1
        fixture.dispatchQueueWrapper.dispatchAsyncExecutesBlock = false
        let transaction = sut.startTransaction(transactionContext: TransactionContext(name: fixture.transactionName, operation: fixture.transactionOperation, sampled: .yes, sampleRate: nil, sampleRand: nil))
        let trans = Dynamic(transaction).toTransaction().asAnyObject
        sut.capture(try XCTUnwrap(trans as? Transaction), with: Scope())

        // Act
        let expectation = expectation(description: "close returns after the shutdownTimeInterval")
        DispatchQueue.global().async {
            self.sut.close()
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 5.0)

        // Assert
        XCTAssertEqual(fixture.client.flushInvocations.count, 1, "close must still close the client after the wait timed out.")
        XCTAssertEqual(fixture.client.flushInvocations.first, 0.0, "The whole shutdownTimeInterval was spent waiting for the capture.")
    }

    func testClose_withoutPendingTransactionCapture_closesClientWithFullShutdownTimeInterval() {
        // Act
        sut.close()

        // Assert
        XCTAssertEqual(fixture.client.flushInvocations.count, 1)
        XCTAssertGreaterThan(fixture.client.flushInvocations.first ?? 0, fixture.options.shutdownTimeInterval - 0.1, "close must not spend the shutdownTimeInterval when nothing is pending.")
    }

    func testCaptureSampledTransaction_RecordsLostEvent() throws {
        let transaction = sut.startTransaction(transactionContext: TransactionContext(name: fixture.transactionName, operation: fixture.transactionOperation, sampled: .no, sampleRate: nil, sampleRand: nil))

        let trans = Dynamic(transaction).toTransaction().asAnyObject
        sut.capture(try XCTUnwrap(trans as? Transaction), with: Scope())
        
        XCTAssertEqual(1, fixture.client.recordLostEvents.count)
        let lostEvent = fixture.client.recordLostEvents.first
        XCTAssertEqual(.transaction, lostEvent?.category)
        XCTAssertEqual(.sampleRate, lostEvent?.reason)
    }
    
    func testCaptureSampledTransaction_withSampleRateRand_RecordsLostEvent() throws {
        // Arrange
        let transaction = sut.startTransaction(
            transactionContext: TransactionContext(
                name: fixture.transactionName,
                operation: fixture.transactionOperation,
                sampled: .no,
                sampleRate: 0.123456789,
                sampleRand: 0.987654321
            )
        )
        // Act
        let trans = Dynamic(transaction).toTransaction().asAnyObject
        sut.capture(try XCTUnwrap(trans as? Transaction), with: Scope())
        
        // Assert
        XCTAssertEqual(1, fixture.client.recordLostEvents.count)
        let lostEvent = fixture.client.recordLostEvents.first
        XCTAssertEqual(lostEvent?.category, .transaction)
        XCTAssertEqual(lostEvent?.reason, .sampleRate)
    }
    
    func testCaptureSampledTransaction_RecordsLostSpans() throws {
        let transaction = sut.startTransaction(transactionContext: TransactionContext(name: fixture.transactionName, operation: fixture.transactionOperation, sampled: .no, sampleRate: nil, sampleRand: nil))
        let trans = Dynamic(transaction).toTransaction().asAnyObject
        
        if let tracer = transaction as? SentryTracer {
            (trans as? Transaction)?.spans = [
                tracer.startChild(operation: "child1"),
                tracer.startChild(operation: "child2"),
                tracer.startChild(operation: "child3")
            ]
        }
        
        sut.capture(try XCTUnwrap(trans as? Transaction), with: Scope())
        
        XCTAssertEqual(1, fixture.client.recordLostEventsWithQauntity.count)
        let lostEvent = fixture.client.recordLostEventsWithQauntity.first
        XCTAssertEqual(.span, lostEvent?.category)
        XCTAssertEqual(.sampleRate, lostEvent?.reason)
        XCTAssertEqual(4, lostEvent?.quantity)
    }

    func testCaptureSampledTransaction_withSampleRateRand_RecordsLostSpans() throws {
        // Arrange
        let transaction = sut.startTransaction(
            transactionContext: TransactionContext(
                name: fixture.transactionName,
                operation: fixture.transactionOperation,
                sampled: .no,
                sampleRate: 0.123456789,
                sampleRand: 0.987654321
            )
        )
        // Act
        let trans = Dynamic(transaction).toTransaction().asAnyObject
        
        if let tracer = transaction as? SentryTracer {
            (trans as? Transaction)?.spans = [
                tracer.startChild(operation: "child1"),
                tracer.startChild(operation: "child2"),
                tracer.startChild(operation: "child3")
            ]
        }
        
        sut.capture(try XCTUnwrap(trans as? Transaction), with: Scope())
        
        // Assert
        XCTAssertEqual(1, fixture.client.recordLostEventsWithQauntity.count)
        let lostEvent = fixture.client.recordLostEventsWithQauntity.first
        XCTAssertEqual(lostEvent?.category, .span)
        XCTAssertEqual(lostEvent?.reason, .sampleRate)
        XCTAssertEqual(lostEvent?.quantity, 4)
    }
    
    func testSaveCrashTransaction_SavesTransaction() throws {
        let scope = fixture.scope
        let sut = SentryHubInternal(client: fixture.client, andScope: scope)
        
        let transaction = sut.startTransaction(transactionContext: TransactionContext(name: fixture.transactionName, operation: fixture.transactionOperation, sampled: .yes, sampleRate: nil, sampleRand: nil))

        let trans = Dynamic(transaction).toTransaction().asAnyObject
        sut.saveCrash(try XCTUnwrap(trans as? Transaction))
        
        let client = fixture.client
        XCTAssertEqual(1, client.saveCrashTransactionInvocations.count)
        XCTAssertEqual(scope, client.saveCrashTransactionInvocations.first?.scope)
        XCTAssertEqual(0, client.recordLostEvents.count)
    }
    
    func testSaveCrashTransaction_withSampleRateRand_SavesTransaction() throws {
        // Arrange
        let scope = fixture.scope
        let sut = SentryHubInternal(client: fixture.client, andScope: scope)
        
        let transaction = sut.startTransaction(
            transactionContext: TransactionContext(
                name: fixture.transactionName,
                operation: fixture.transactionOperation,
                sampled: .yes,
                sampleRate: 0.123456789,
                sampleRand: 0.987654321
            )
        )

        // Act
        let trans = Dynamic(transaction).toTransaction().asAnyObject
        sut.saveCrash(try XCTUnwrap(trans as? Transaction))
        
        // Assert
        let client = fixture.client
        XCTAssertEqual(1, client.saveCrashTransactionInvocations.count)
        XCTAssertEqual(scope, client.saveCrashTransactionInvocations.first?.scope)
        XCTAssertEqual(0, client.recordLostEvents.count)
    }
    
    func testSaveCrashTransaction_NotSampled_DoesNotSaveTransaction() throws {
        let scope = fixture.scope
        let sut = SentryHubInternal(client: fixture.client, andScope: scope)
        
        let transaction = sut.startTransaction(transactionContext: TransactionContext(name: fixture.transactionName, operation: fixture.transactionOperation, sampled: .no, sampleRate: nil, sampleRand: nil))

        let trans = Dynamic(transaction).toTransaction().asAnyObject
        sut.saveCrash(try XCTUnwrap(trans as? Transaction))
        
        XCTAssertEqual(self.fixture.client.saveCrashTransactionInvocations.count, 0)
    }

    func testSaveCrashTransaction_NotSampledWithSampleRateRand_DoesNotSaveTransaction() throws {
        let scope = fixture.scope
        let sut = SentryHubInternal(client: fixture.client, andScope: scope)
        
        let transaction = sut.startTransaction(
            transactionContext: TransactionContext(
                name: fixture.transactionName,
                operation: fixture.transactionOperation,
                sampled: .no,
                sampleRate: 0.123456789,
                sampleRand: 0.987654321
            )
        )

        let trans = Dynamic(transaction).toTransaction().asAnyObject
        sut.saveCrash(try XCTUnwrap(trans as? Transaction))
        
        XCTAssertEqual(self.fixture.client.saveCrashTransactionInvocations.count, 0)
    }
    
    func testCaptureMessageWithScope() {
        fixture.getSut().capture(message: fixture.message, scope: fixture.scope)
        
        XCTAssertEqual(1, fixture.client.captureMessageWithScopeInvocations.count)
        if let messageArguments = fixture.client.captureMessageWithScopeInvocations.first {
            XCTAssertEqual(fixture.message, messageArguments.message)
            XCTAssertEqual(fixture.scope, messageArguments.scope)
        }
    }
    
    func testCaptureMessageWithoutScope() {
        fixture.getSut(fixture.options, fixture.scope).capture(message: fixture.message)
        
        XCTAssertEqual(1, fixture.client.captureMessageWithScopeInvocations.count)
        if let messageArguments = fixture.client.captureMessageWithScopeInvocations.first {
            XCTAssertEqual(fixture.message, messageArguments.message)
            XCTAssertEqual(fixture.scope, messageArguments.scope)
        }
    }
    
    func testCaptureLog() {
        let hub = fixture.getSut(fixture.options, fixture.scope)
        (hub._swiftLogger as! SentryLogger).info("Test log message")
        
        XCTAssertEqual(1, fixture.client.captureLogInvocations.count)
        if let logArguments = fixture.client.captureLogInvocations.first {
            XCTAssertEqual("Test log message", logArguments.log.body)
            XCTAssertEqual(fixture.scope, logArguments.scope)
        }
    }
    
    // MARK: - Replay Attributes Tests
    
#if canImport(UIKit) && !SENTRY_NO_UI_FRAMEWORK
#if os(iOS) || os(tvOS)
    func testCaptureLog_ReplayAttributes_SessionMode_AddsReplayId() throws {
        // Setup replay integration
        let replayOptions = SentryReplayOptions(sessionSampleRate: 1.0, onErrorSampleRate: 0.0)
        fixture.options.sessionReplay = replayOptions
        
        let replayIntegration = try XCTUnwrap(SentrySessionReplayIntegration(with: fixture.options, dependencies: SentryDependencyContainer.sharedInstance()))
        replayIntegration.addItselfToSentryHub(hub: sut)
        
        // Set replayId on scope (session mode)
        let replayId = "12345678-1234-1234-1234-123456789012"
        fixture.scope.replayId = replayId
        
        let sut = fixture.getSut(fixture.options, fixture.scope)
        (sut._swiftLogger as! SentryLogger).info("Test message")
        
        XCTAssertEqual(1, fixture.client.captureLogInvocations.count)
        let capturedLog = fixture.client.captureLogInvocations.first?.log
        XCTAssertEqual(capturedLog?.attributes["sentry.replay_id"]?.value as? String, replayId)
        XCTAssertNil(capturedLog?.attributes["sentry._internal.replay_is_buffering"])
    }
    
    func testCaptureLog_ReplayAttributes_BufferMode_AddsReplayIdAndBufferingFlag() {
        // Set up buffer mode: hub has an ID, but scope.replayId is nil
        let mockReplayId = SentryId()
        let testHub = TestHub(client: fixture.client, andScope: fixture.scope)
        testHub.mockReplayId = mockReplayId.sentryIdString
        fixture.scope.replayId = nil
        
        (testHub._swiftLogger as! SentryLogger).info("Test message")
        
        XCTAssertEqual(1, fixture.client.captureLogInvocations.count)
        let capturedLog = fixture.client.captureLogInvocations.first?.log
        let replayIdString = capturedLog?.attributes["sentry.replay_id"]?.value as? String
        XCTAssertEqual(replayIdString, mockReplayId.sentryIdString)
        XCTAssertEqual(capturedLog?.attributes["sentry._internal.replay_is_buffering"]?.value as? Bool, true)
    }
    
    func testCaptureLog_ReplayAttributes_NoReplay_NoAttributesAdded() {
        // Don't set up replay integration
        let sut = fixture.getSut(fixture.options, fixture.scope)
        
        (sut._swiftLogger as! SentryLogger).info("Test message")
        
        XCTAssertEqual(1, fixture.client.captureLogInvocations.count)
        let capturedLog = fixture.client.captureLogInvocations.first?.log
        XCTAssertNil(capturedLog?.attributes["sentry.replay_id"])
        XCTAssertNil(capturedLog?.attributes["sentry._internal.replay_is_buffering"])
    }
    
    func testCaptureLog_ReplayAttributes_BothSessionAndScopeReplayId_SessionMode() {
        // Session mode: scope has the ID, hub also has one
        let replayId = "12345678-1234-1234-1234-123456789012"
        let testHub = TestHub(client: fixture.client, andScope: fixture.scope)
        testHub.mockReplayId = replayId
        fixture.scope.replayId = replayId
        
        (testHub._swiftLogger as! SentryLogger).info("Test message")
        
        XCTAssertEqual(1, fixture.client.captureLogInvocations.count)
        let capturedLog = fixture.client.captureLogInvocations.first?.log
        // Session mode should use scope's ID (takes precedence) and not add buffering flag
        XCTAssertEqual(capturedLog?.attributes["sentry.replay_id"]?.value as? String, replayId)
        XCTAssertNil(capturedLog?.attributes["sentry._internal.replay_is_buffering"])
    }
#endif
#endif
    
    func testCaptureErrorWithScope() {
        fixture.getSut().capture(error: fixture.error, scope: fixture.scope).assertIsNotEmpty()
        
        XCTAssertEqual(1, fixture.client.captureErrorWithScopeInvocations.count)
        if let errorArguments = fixture.client.captureErrorWithScopeInvocations.first {
            XCTAssertEqual(fixture.error, errorArguments.error as NSError)
            XCTAssertEqual(fixture.scope, errorArguments.scope)
        }
    }

    func testCaptureErrorWithSessionWithScope() throws {
        // Arrange
        let sut = fixture.getSut()
        sut.startSession()

        // Act
        sut.capture(error: fixture.error, scope: fixture.scope).assertIsNotEmpty()

        // Assert
        XCTAssertEqual(1, fixture.client.captureErrorWithScopeInvocations.count)
        if let errorArguments = fixture.client.captureErrorWithScopeInvocations.first {
            XCTAssertEqual(fixture.error, errorArguments.error as NSError)
            XCTAssertEqual(fixture.scope, errorArguments.scope)
        }
        
        // only session init is sent
        XCTAssertEqual(fixture.client.captureSessionInvocations.count, 1)

        let actualSession = try XCTUnwrap(sut.session)
        XCTAssertEqual(actualSession.errors, 1)
        XCTAssertEqual(actualSession.status, SentrySessionStatus.ok)
    }
    
    func testCaptureErrorBeforeSessionStart() {
        let sut = fixture.getSut()
        sut.capture(error: fixture.error, scope: fixture.scope).assertIsNotEmpty()
        sut.startSession()
        
        XCTAssertEqual(fixture.client.captureErrorWithScopeInvocations.count, 1)
        XCTAssertEqual(fixture.client.captureSessionInvocations.count, 1)
        
        if let session = fixture.client.captureSessionInvocations.first {
            XCTAssertEqual(session.errors, 1)
        }
    }
    
    func testCaptureErrorBeforeSessionStart_DisabledAutoSessionTracking() {
        fixture.options.enableAutoSessionTracking = false
        let sut = fixture.getSut()
        sut.capture(error: fixture.error, scope: fixture.scope).assertIsNotEmpty()
        sut.startSession()
        
        XCTAssertEqual(fixture.client.captureErrorWithScopeInvocations.count, 1)
        XCTAssertEqual(fixture.client.captureSessionInvocations.count, 1)
        
        if let session = fixture.client.captureSessionInvocations.first {
            XCTAssertEqual(session.errors, 0)
        }
    }
    
    func testCaptureError_SessionWithDefaultEnvironment() {
        let sut = fixture.getSut()
        sut.startSession()
        sut.capture(error: fixture.error, scope: fixture.scope).assertIsNotEmpty()
        
        XCTAssertEqual(fixture.client.captureSessionInvocations.count, 1)
        
        if let session = fixture.client.captureSessionInvocations.first {
            XCTAssertEqual(session.environment, "production")
        }
    }
    
    func testCaptureError_SessionWithEnvironmentFromOptions() {
        fixture.options.environment = "test-env"
        let sut = fixture.getSut()
        sut.startSession()
        sut.capture(error: fixture.error, scope: fixture.scope).assertIsNotEmpty()
        
        XCTAssertEqual(fixture.client.captureSessionInvocations.count, 1)
        
        if let session = fixture.client.captureSessionInvocations.first {
            XCTAssertEqual(session.environment, "test-env")
        }
    }
    
    func testCaptureErrorWithoutScope() {
        fixture.getSut(fixture.options, fixture.scope).capture(error: fixture.error).assertIsNotEmpty()
        
        XCTAssertEqual(1, fixture.client.captureErrorWithScopeInvocations.count)
        if let errorArguments = fixture.client.captureErrorWithScopeInvocations.first {
            XCTAssertEqual(fixture.error, errorArguments.error as NSError)
            XCTAssertEqual(fixture.scope, errorArguments.scope)
        }
    }
    
    func testCaptureExceptionWithScope() {
        fixture.getSut().capture(exception: fixture.exception, scope: fixture.scope).assertIsNotEmpty()
        
        XCTAssertEqual(1, fixture.client.captureExceptionWithScopeInvocations.count)
        if let errorArguments = fixture.client.captureExceptionWithScopeInvocations.first {
            XCTAssertEqual(fixture.exception, errorArguments.exception)
            XCTAssertEqual(fixture.scope, errorArguments.scope)
        }
    }
    
    func testCaptureExceptionWithoutScope() {
        fixture.getSut(fixture.options, fixture.scope).capture(exception: fixture.exception).assertIsNotEmpty()

        XCTAssertEqual(1, fixture.client.captureExceptionWithScopeInvocations.count)
        if let errorArguments = fixture.client.captureExceptionWithScopeInvocations.first {
            XCTAssertEqual(fixture.exception, errorArguments.exception)
            XCTAssertEqual(fixture.scope, errorArguments.scope)
        }
    }

    func testCaptureMessage_withAttachAllThreads_forwardsToClient() {
        fixture.getSut().captureMessage(fixture.message, with: fixture.scope, attachAllThreads: NSNumber(value: true))

        XCTAssertEqual(1, fixture.client.captureMessageWithScopeAttachAllThreadsInvocations.count)
        if let args = fixture.client.captureMessageWithScopeAttachAllThreadsInvocations.first {
            XCTAssertEqual(fixture.message, args.message)
            XCTAssertEqual(fixture.scope, args.scope)
            XCTAssertEqual(NSNumber(value: true), args.attachAllThreads)
        }
    }

    func testCaptureError_withAttachAllThreads_forwardsToClient() {
        fixture.getSut().captureError(fixture.error, with: fixture.scope, attachAllThreads: NSNumber(value: true)).assertIsNotEmpty()

        XCTAssertEqual(1, fixture.client.captureErrorWithScopeAttachAllThreadsInvocations.count)
        if let args = fixture.client.captureErrorWithScopeAttachAllThreadsInvocations.first {
            XCTAssertEqual(fixture.error, args.error as NSError)
            XCTAssertEqual(fixture.scope, args.scope)
            XCTAssertEqual(NSNumber(value: true), args.attachAllThreads)
        }
    }

    func testCaptureException_withAttachAllThreads_forwardsToClient() {
        fixture.getSut().capture(fixture.exception, with: fixture.scope, attachAllThreads: NSNumber(value: true)).assertIsNotEmpty()

        XCTAssertEqual(1, fixture.client.captureExceptionWithScopeAttachAllThreadsInvocations.count)
        if let args = fixture.client.captureExceptionWithScopeAttachAllThreadsInvocations.first {
            XCTAssertEqual(fixture.exception, args.exception)
            XCTAssertEqual(fixture.scope, args.scope)
            XCTAssertEqual(NSNumber(value: true), args.attachAllThreads)
        }
    }

    func testCaptureMultipleExceptionsInParallel_IncrementsSessionCount() throws {
        // Arrange
        let captureCount = 100

        let sut = fixture.getSut()

        sut.startSession()

        let expectation = XCTestExpectation(description: "Capture error")
        expectation.expectedFulfillmentCount = captureCount
        expectation.assertForOverFulfill = true

        // Act
        for _ in 0..<captureCount {

            fixture.queue.async {
                sut.capture(exception: self.fixture.exception, scope: self.fixture.scope)
                expectation.fulfill()
            }
        }

        // This verifies session synchronization, not capture performance. CPU-constrained visionOS
        // runners have exceeded five seconds, so use a generous timeout that still detects a
        // deadlock before the overall test runner timeout.
        wait(for: [expectation], timeout: 30.0)

        // Assert
        let session = try XCTUnwrap(sut.session)
        XCTAssertEqual(session.errors, UInt(captureCount))
    }

    func testCaptureMultipleErrorsInParallel_IncrementsSessionCount() throws {
        // Arrange
        let captureCount = 100

        let sut = fixture.getSut()

        sut.startSession()

        let expectation = XCTestExpectation(description: "Capture error")
        expectation.expectedFulfillmentCount = captureCount
        expectation.assertForOverFulfill = true

        // Act
        for _ in 0..<captureCount {

            fixture.queue.async {
                sut.capture(error: self.fixture.error, scope: self.fixture.scope)
                expectation.fulfill()
            }
        }

        // This verifies session synchronization, not capture performance. CPU-constrained visionOS
        // runners have exceeded five seconds, so use a generous timeout that still detects a
        // deadlock before the overall test runner timeout.
        wait(for: [expectation], timeout: 30.0)

        // Assert
        let session = try XCTUnwrap(sut.session)
        XCTAssertEqual(session.errors, UInt(captureCount))
    }

    func testStartSession_NotifiesSessionListenerOnMainQueue() {
        let listener = TestSessionListener()
        sut.registerSessionListener(listener)
        fixture.dispatchQueueWrapper.blockBeforeMainBlock = { false }

        sut.startSession()

        XCTAssertEqual(1, fixture.dispatchQueueWrapper.blockOnMainInvocations.count)
        XCTAssertEqual(0, listener.startedSessions.count)

        fixture.dispatchQueueWrapper.blockOnMainInvocations.last?()

        XCTAssertEqual(1, listener.startedSessions.count)
    }

    func testEndSession_NotifiesSessionListenerOnMainQueue() {
        sut.startSession()

        let listener = TestSessionListener()
        sut.registerSessionListener(listener)
        fixture.dispatchQueueWrapper.blockBeforeMainBlock = { false }

        sut.endSession()

        XCTAssertEqual(1, fixture.dispatchQueueWrapper.blockOnMainInvocations.count)
        XCTAssertEqual(0, listener.endedSessions.count)

        fixture.dispatchQueueWrapper.blockOnMainInvocations.last?()

        XCTAssertEqual(1, listener.endedSessions.count)
    }

    func testCloseCachedSession_whenActiveCrashReporterCrashedLastLaunch_shouldPreserveCurrentSession() {
        // -- Arrange --
        let activeCrashReporterState = TestSentryCrashReporterState()
        activeCrashReporterState.internalCrashedLastLaunch = true
        SentryDependencyContainer.sharedInstance().activeCrashReporterStateOverride = activeCrashReporterState
        let sut = SentryHubInternal(client: fixture.client, andScope: nil)
        let currentSession = SentrySession(releaseName: "1.0.0", distinctId: "test-installation")
        fixture.client.fileManager.storeCurrentSession(currentSession)

        // -- Act --
        sut.closeCachedSession(withTimestamp: fixture.currentDateProvider.date())

        // -- Assert --
        XCTAssertFalse(fixture.crashReporterState.crashedLastLaunch)
        XCTAssertEqual(fixture.client.fileManager.readCurrentSession()?.sessionId, currentSession.sessionId)
        XCTAssertEqual(fixture.client.captureSessionInvocations.count, 0)
    }

    func testCaptureEventIncrementingSessionErrorCount_WithStartedSession_OnlySendsSessionInit() {
        let sut = fixture.getSut()
        sut.startSession()

        let event = fixture.event
        sut.captureErrorEvent(event: event).assertIsNotEmpty()

        XCTAssertEqual(fixture.client.captureEventIncrementingSessionErrorCountInvocations.count, 1)
        if let eventArguments = fixture.client.captureEventIncrementingSessionErrorCountInvocations.first {
            XCTAssertEqual(eventArguments.event.eventId, event.eventId)

            XCTAssertEqual(eventArguments.scope, sut.scope)
        }

        // only session init is sent
        XCTAssertEqual(1, fixture.client.captureSessionInvocations.count)
    }

    func testCaptureClientIsNil_ReturnsEmptySentryId() {
        sut.bindClient(nil)
        
        XCTAssertEqual(SentryId.empty, sut.capture(error: fixture.error))
        XCTAssertEqual(0, fixture.client.captureErrorWithScopeInvocations.count)
        
        XCTAssertEqual(SentryId.empty, sut.capture(message: fixture.message, scope: fixture.scope))
        XCTAssertEqual(0, fixture.client.captureMessageWithScopeInvocations.count)
        
        XCTAssertEqual(SentryId.empty, sut.capture(event: fixture.event))
        XCTAssertEqual(0, fixture.client.captureEventInvocations.count)
        
        XCTAssertEqual(SentryId.empty, sut.capture(exception: fixture.exception))
        XCTAssertEqual(0, fixture.client.captureExceptionWithScopeInvocations.count)
    }
    
    func testCaptureFatalEvent_CrashedSessionExists() {
        sut = fixture.getSut(fixture.options, fixture.scope)
        givenCrashedSession()
        
        assertNoCrashedSessionSent()
        
        let environment = "test"
        sut.configureScope { $0.setEnvironment(environment) }
        sut.captureFatalEvent(fixture.event)
        assertEventSentWithSession(scopeEnvironment: environment)
        
        // Make sure further crash events are sent
        sut.captureFatalEvent(fixture.event)
        assertFatalEventSent()
    }
    
    func testCaptureFatalEventWithResult_whenBeforeSendDropsEvent_shouldDeleteCrashedSession() throws {
        let options = fixture.options
        options.beforeSend = { _ in nil }
        let client = SentryClientInternal(options: options, fileManager: fixture.fileManager)
        let hub = SentryHubInternal(client: client, andScope: fixture.scope)
        fixture.fileManager.storeCrashedSession(fixture.crashedSession)

        let eventId = hub.captureFatalEvent(
            fixture.event,
            scope: fixture.scope,
            preserveCrashedSessionOnFailure: true
        )

        XCTAssertEqual(eventId, SentryId.empty)
        XCTAssertFalse(client.isDisabled)
        XCTAssertIdentical(hub.getClient(), client)
        XCTAssertNil(fixture.fileManager.readCrashedSession())
    }

    func testCaptureFatalEventWithResult_whenClientIsDisabled_shouldPreserveCrashedSession() throws {
        let options = fixture.options
        options.enabled = false
        let client = SentryClientInternal(options: options, fileManager: fixture.fileManager)
        let hub = SentryHubInternal(client: client, andScope: fixture.scope)
        fixture.fileManager.storeCrashedSession(fixture.crashedSession)

        let eventId = hub.captureFatalEvent(
            fixture.event,
            scope: fixture.scope,
            preserveCrashedSessionOnFailure: true
        )

        XCTAssertEqual(eventId, SentryId.empty)
        XCTAssertTrue(client.isDisabled)
        XCTAssertEqual(
            fixture.fileManager.readCrashedSession()?.sessionId,
            fixture.crashedSession.sessionId
        )
    }

    func testCaptureFatalEvent_ManualSessionTracking_CrashedSessionExists() {
        givenAutoSessionTrackingDisabled()
        
        givenCrashedSession()
        
        assertNoCrashedSessionSent()
        
        let environment = "test"
        sut.configureScope { $0.setEnvironment(environment) }
        sut.captureFatalEvent(fixture.event)
        
        assertEventSentWithSession(scopeEnvironment: environment)
        
        // Make sure further crash events are sent
        sut.captureFatalEvent(fixture.event)
        assertFatalEventSent()
    }
    
    func testCaptureFatalEvent_CrashedSessionDoesNotExist() {
        sut.startSession() // there is already an existing session
        sut.captureFatalEvent(fixture.event)
        
        assertNoCrashedSessionSent()
        assertFatalEventSent()
    }
    
    /**
     * When autoSessionTracking is just enabled and there is a previous crash on the disk there is no session on the disk.
     */
    func testCaptureFatalEvent_CrashExistsButNoSessionExists() {
        sut.captureFatalEvent(fixture.event)
        
        assertFatalEventSent()
    }
    
    func testCaptureFatalEvent_WithoutExistingSessionAndAutoSessionTrackingEnabled() {
        givenAutoSessionTrackingDisabled()
        
        sut.captureFatalEvent(fixture.event)
        
        assertFatalEventSent()
    }
    
    func testCaptureFatalEvent_ClientIsNil() {
        sut = fixture.getSut()
        sut.bindClient(nil)
        
        givenCrashedSession()
        sut.captureFatalEvent(fixture.event)
        
        assertNoEventsSent()
    }
    
    func testCaptureFatalEvent_ClientHasNoReleaseName() {
        sut = fixture.getSut()
        let options = fixture.options
        options.releaseName = nil
        let client = SentryClientInternal(options: options)
        sut.bindClient(client)
        
        givenCrashedSession()
        sut.captureFatalEvent(fixture.event)
        
        assertNoEventsSent()
    }
    
#if (os(iOS) || os(tvOS))
    func testCaptureFatalAppHangEvent_AbnormalSessionExists() {
        // Arrange
        sut = fixture.getSut(fixture.options, fixture.scope)
        givenAbnormalSession()
        
        assertNoAbnormalSessionSent()
        
        let environment = "test"
        sut.configureScope { $0.setEnvironment(environment) }
        
        // Act
        sut.captureFatalAppHang(fixture.event)
        
        // Assert
        assertEventSentWithSession(scopeEnvironment: environment, sessionStatus: .abnormal, abnormalMechanism: "anr_foreground")
    }
    
    func testCaptureFatalAppHangEvent_ManualSessionTracking_AbnormalSessionExists() {
        // Arrange
        givenAutoSessionTrackingDisabled()
        givenAbnormalSession()
        assertNoAbnormalSessionSent()
        
        let environment = "test"
        sut.configureScope { $0.setEnvironment(environment) }
        
        // Act
        sut.captureFatalAppHang(fixture.event)
        
        // Assert
        assertEventSentWithSession(scopeEnvironment: environment, sessionStatus: .abnormal, abnormalMechanism: "anr_foreground")
    }
    
    func testCaptureFatalAppHangEvent_AbnormalSessionDoesNotExist() {
        // Arrange
        sut.startSession() // there is already an existing session
        
        // Act
        sut.captureFatalAppHang(fixture.event)
        
        // Assert
        assertNoAbnormalSessionSent()
        assertFatalEventSent()
    }
    
    /**
     * When autoSessionTracking is just enabled and there is a previous fatal app hang on the disk there is no session on the disk.
     */
    func testCaptureFatalAppHangEvent_FatalAppHangExistsButNoSessionExists() {
        // Act
        sut.captureFatalAppHang(fixture.event)
        
        // Assert
        assertFatalEventSent()
    }
    
    func testCaptureFatalAppHangEvent_WithoutExistingSessionAndAutoSessionTrackingEnabled() {
        // Arrange
        givenAutoSessionTrackingDisabled()
        
        // Act
        sut.captureFatalAppHang(fixture.event)
        
        // Assert
        assertFatalEventSent()
    }
    
    func testCaptureFatalAppHangEvent_ClientIsNil() {
        // Arrange
        sut = fixture.getSut()
        sut.bindClient(nil)
        
        // Act
        givenAbnormalSession()
        sut.captureFatalAppHang(fixture.event)
        
        // Assert
        assertNoEventsSent()
    }
    
    func testCaptureFatalAppHangEvent_ClientHasNoReleaseName() {
        // Arrange
        sut = fixture.getSut()
        let options = fixture.options
        options.releaseName = nil
        let client = SentryClientInternal(options: options)
        sut.bindClient(client)
        
        // Act
        givenAbnormalSession()
        sut.captureFatalAppHang(fixture.event)
        
        // Assert
        assertNoEventsSent()
    }
#endif

    func testCaptureEnvelope_WithEventWithError() throws {
        sut.startSession()
        
        captureEventEnvelope(level: SentryLevel.error)
        
        try assertSessionWithIncrementedErrorCountedAdded()
    }

    func testCaptureEnvelope_WithEventWithoutExceptionMechanism() throws {
        sut.startSession()
        
        try captureFatalEventWithoutExceptionMechanism()
        
        try assertSessionWithIncrementedErrorCountedAdded()
    }

    func testCaptureEnvelope_WithEventWithFatal() throws {
        sut.startSession()
        
        captureEventEnvelope(level: SentryLevel.fatal)
        
        try assertSessionWithIncrementedErrorCountedAdded()
    }

    func testCaptureEnvelope_WithEventWithNoLevel() throws {
        sut.startSession()
        
        let envelope = try givenEnvelopeWithModifiedEvent { eventDict in
            eventDict.removeValue(forKey: "level")
        }
        sut.capture(envelope)
        
        try assertSessionWithIncrementedErrorCountedAdded()
    }

    func testCaptureEnvelope_WithEventWithGarbageLevel() throws {
        sut.startSession()
        
        let envelope = try givenEnvelopeWithModifiedEvent { eventDict in
            eventDict["level"] = "Garbage"
        }
        sut.capture(envelope)
        
        try assertSessionWithIncrementedErrorCountedAdded()
    }

    func testCaptureEnvelope_WithEventWithFatal_SessionNotStarted() throws {
        captureEventEnvelope(level: SentryLevel.fatal)

        try assertNoSessionAddedToCapturedEnvelope()
    }

    func testCaptureEnvelope_WithEventWithWarning() throws {
        sut.startSession()

        captureEventEnvelope(level: SentryLevel.warning)

        try assertNoSessionAddedToCapturedEnvelope()
    }

    func testCaptureEnvelope_WithClientNil() {
        sut.bindClient(nil)
        captureEventEnvelope(level: SentryLevel.warning)
        
        assertNoEnvelopesCaptured()
    }
    
    func testCaptureReplay() throws {
        class SentryClientMockReplay: SentryClientInternal {
            var replayEvent: SentryReplayEvent?
            var replayRecording: SentryReplayRecording?
            var videoUrl: URL?
            var scope: Scope?
            override func capture(_ event: Any, replayRecording recording: Any, video videoURL: URL, with scope: Scope) {
                self.replayEvent = event as? SentryReplayEvent
                self.replayRecording = recording as? SentryReplayRecording
                self.videoUrl = videoURL
                self.scope = scope
            }
        }
        let mockClient = SentryClientMockReplay(options: fixture.options)
        
        let replayEvent = SentryReplayEvent(eventId: SentryId(), replayStartTimestamp: Date(), replayType: .buffer, segmentId: 1)
        let replayRecording = SentryReplayRecording(segmentId: 3, size: 200, start: Date(timeIntervalSince1970: 2), duration: 5_000, frameCount: 5, frameRate: 1, height: 930, width: 390, extraEvents: [])
        let videoUrl = try XCTUnwrap(URL(string: "https://sentry.io"))
        
        sut.bindClient(mockClient)
        sut.captureReplayEvent(replayEvent, replayRecording: replayRecording, video: videoUrl)
        
        XCTAssertEqual(mockClient?.replayEvent, replayEvent)
        XCTAssertEqual(mockClient?.replayRecording, replayRecording)
        XCTAssertEqual(mockClient?.videoUrl, videoUrl)
        XCTAssertEqual(mockClient?.scope, sut.scope)
    }

    func testCaptureEnvelope_WithSession() {
        let envelope = SentryEnvelope(session: SentrySession(releaseName: "", distinctId: ""))
        sut.capture(envelope)
        
        XCTAssertEqual(1, fixture.client.captureEnvelopeInvocations.count)
        XCTAssertEqual(envelope, fixture.client.captureEnvelopeInvocations.first)
    }

    func testCaptureEnvelope_WithUnhandledException() throws {
        sut.startSession()
        
        fixture.currentDateProvider.setDate(date: Date(timeIntervalSince1970: 2))
        
        let event = TestData.event
        event.level = .error
        event.exceptions = [TestData.exception]
        event.exceptions?.first?.mechanism?.handled = false
        sut.capture(SentryEnvelope(event: event))

        //Check whether session was finished as crashed
        let envelope = fixture.client.captureEnvelopeInvocations.first
        let sessionEnvelopeItem = envelope?.items.first(where: { $0.header.type == "session" })
        
        let json = try XCTUnwrap((try JSONSerialization.jsonObject(with: XCTUnwrap(sessionEnvelopeItem?.data))) as? [String: Any])
        
        XCTAssertEqual(json["timestamp"] as? String, "1970-01-01T00:00:02.000Z")
        XCTAssertEqual(json["status"] as? String, "crashed")
    }

    func testCaptureEnvelope_WithHandledException() {
        sut.startSession()
        
        let beginSession = sut.session
        
        let event = TestData.event
        event.level = .error
        event.exceptions = [TestData.exception]
        sut.capture(SentryEnvelope(event: event))
        
        let endSession = sut.session
        
        XCTAssertEqual(beginSession, endSession)
    }

    func testStoreEnvelope_WithUnhandledException_KeepsCrashedStatus() throws {
        // -- Arrange --
        sut.startSession()
        fixture.currentDateProvider.setDate(date: Date(timeIntervalSince1970: 2))

        // -- Act --
        sut.store(givenUnhandledExceptionEnvelope())

        // -- Assert --
        let envelope = try XCTUnwrap(fixture.client.storedEnvelopeInvocations.first)
        let sessionItem = try XCTUnwrap(envelope.items.first(where: { $0.header.type == "session" }))
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(sessionItem.data)) as? [String: Any])

        XCTAssertEqual("crashed", json["status"] as? String)
    }

    func testStoreEnvelope_whenDeserializedEventEnvelope_shouldMarkEventItemHighPriority() throws {
        // -- Arrange --
        sut.startSession()
        let rawData = try XCTUnwrap(SentrySerializationSwift.data(with: givenUnhandledExceptionEnvelope()))
        let deserialized = try XCTUnwrap(SentrySerializationSwift.envelope(with: rawData))
        XCTAssertFalse(deserialized.isHighPriority)

        // -- Act --
        sut.store(deserialized)

        // -- Assert --
        let stored = try XCTUnwrap(fixture.client.storedEnvelopeInvocations.first)
        XCTAssertTrue(stored.isHighPriority)
        let eventItem = try XCTUnwrap(stored.items.first(where: { $0.header.type == SentryEnvelopeItemTypes.event }))
        let sessionItem = try XCTUnwrap(stored.items.first(where: { $0.header.type == SentryEnvelopeItemTypes.session }))
        XCTAssertTrue(eventItem.isHighPriority)
        XCTAssertFalse(sessionItem.isHighPriority)
    }

    func testStoreEnvelope_whenSessionOnlyEnvelope_shouldNotMarkHighPriority() throws {
        // -- Arrange --
        let sessionEnvelope = SentryEnvelope(session: SentrySession(releaseName: "1.0.0", distinctId: "some-id"))

        // -- Act --
        sut.store(sessionEnvelope)

        // -- Assert --
        let stored = try XCTUnwrap(fixture.client.storedEnvelopeInvocations.first)
        XCTAssertFalse(stored.isHighPriority)
    }

    // MARK: - captureNonTerminating

    func testCaptureNonTerminating_whenUnhandledException_shouldKeepSessionOkAndPendingUnhandled() throws {
        // -- Arrange --
        sut.startSession()

        // -- Act --
        sut.captureNonTerminating(givenUnhandledExceptionEnvelope())

        // -- Assert --
        let session = try XCTUnwrap(sut.session)
        XCTAssertEqual(SentrySessionStatus.ok, session.status)
        XCTAssertTrue(session.pendingUnhandled)
        XCTAssertEqual(1, session.errors)
    }

    func testCaptureNonTerminating_whenUnhandledException_shouldKeepSameSessionAndNotStartNewOne() throws {
        // -- Arrange --
        sut.startSession()
        let sessionIdBefore = try XCTUnwrap(sut.session?.sessionId)
        let capturedSessionsBefore = fixture.client.captureSessionInvocations.count

        // -- Act --
        sut.captureNonTerminating(givenUnhandledExceptionEnvelope())

        // -- Assert --
        XCTAssertEqual(sessionIdBefore, try XCTUnwrap(sut.session?.sessionId))
        XCTAssertEqual(capturedSessionsBefore, fixture.client.captureSessionInvocations.count)
    }

    func testCaptureNonTerminating_whenUnhandledException_shouldAttachStillRunningSessionToEnvelope() throws {
        // -- Arrange --
        sut.startSession()

        // -- Act --
        sut.captureNonTerminating(givenUnhandledExceptionEnvelope())

        // -- Assert --
        XCTAssertEqual(1, fixture.client.captureEnvelopeInvocations.count)
        let capturedEnvelope = try XCTUnwrap(fixture.client.captureEnvelopeInvocations.first)
        let sessionItem = try XCTUnwrap(capturedEnvelope.items.first(where: { $0.header.type == "session" }))
        let sentSession = try XCTUnwrap(SentrySerializationSwift.session(with: try XCTUnwrap(sessionItem.data)))

        // The session is still running, so it's only an intermediate update. It gets the unhandled
        // status when it ends.
        XCTAssertEqual(SentrySessionStatus.ok, sentSession.status)
        XCTAssertEqual(1, sentSession.errors)
    }

    func testCaptureNonTerminating_whenUnhandledException_shouldNotSendPendingUnhandledFlagToSentry() throws {
        // -- Arrange --
        sut.startSession()

        // -- Act --
        sut.captureNonTerminating(givenUnhandledExceptionEnvelope())

        // -- Assert --
        let capturedEnvelope = try XCTUnwrap(fixture.client.captureEnvelopeInvocations.first)
        let sessionItem = try XCTUnwrap(capturedEnvelope.items.first(where: { $0.header.type == "session" }))
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: try XCTUnwrap(sessionItem.data)) as? [String: Any])

        XCTAssertNil(json["pending_unhandled"])
    }

    func testCaptureNonTerminating_whenUnhandledException_shouldPersistPendingSession() throws {
        // -- Arrange --
        sut.startSession()

        // -- Act --
        sut.captureNonTerminating(givenUnhandledExceptionEnvelope())

        // -- Assert --
        let persistedSession = try XCTUnwrap(fixture.fileManager.readCurrentSession())
        XCTAssertTrue(persistedSession.pendingUnhandled)
        XCTAssertEqual(SentrySessionStatus.ok, persistedSession.status)
        XCTAssertEqual(1, persistedSession.errors)
    }

    func testCaptureNonTerminating_whenUnhandledExceptionTwice_shouldIncrementErrorsTwiceAndStayPending() throws {
        // -- Arrange --
        sut.startSession()

        // -- Act --
        sut.captureNonTerminating(givenUnhandledExceptionEnvelope())
        sut.captureNonTerminating(givenUnhandledExceptionEnvelope())

        // -- Assert --
        let session = try XCTUnwrap(sut.session)
        XCTAssertEqual(2, session.errors)
        XCTAssertTrue(session.pendingUnhandled)
        XCTAssertEqual(SentrySessionStatus.ok, session.status)
    }

    func testCaptureNonTerminating_whenUnhandledExceptionAndSessionEnds_shouldEndSessionAsUnhandled() throws {
        // -- Arrange --
        sut.startSession()
        sut.captureNonTerminating(givenUnhandledExceptionEnvelope())

        // -- Act --
        sut.endSession()

        // -- Assert --
        let endedSession = try XCTUnwrap(fixture.client.captureSessionInvocations.last)
        XCTAssertEqual(SentrySessionStatus.unhandled, endedSession.status)
        XCTAssertEqual(1, endedSession.errors)
    }

    func testCaptureNonTerminating_whenUnhandledExceptionAndNewSessionStarts_shouldEndPreviousSessionAsUnhandled() throws {
        // -- Arrange --
        sut.startSession()
        let pendingSessionId = try XCTUnwrap(sut.session?.sessionId)
        sut.captureNonTerminating(givenUnhandledExceptionEnvelope())

        // -- Act --
        sut.startSession()

        // -- Assert --
        let endedSession = try XCTUnwrap(fixture.client.captureSessionInvocations.last)
        XCTAssertEqual(pendingSessionId, endedSession.sessionId)
        XCTAssertEqual(SentrySessionStatus.unhandled, endedSession.status)
        XCTAssertEqual(1, endedSession.errors)

        let newSession = try XCTUnwrap(sut.session)
        XCTAssertNotEqual(pendingSessionId, newSession.sessionId)
        XCTAssertEqual(SentrySessionStatus.ok, newSession.status)
        XCTAssertFalse(newSession.pendingUnhandled)
    }

    func testCaptureNonTerminating_whenHandledException_shouldAttachSessionAndNotBePendingUnhandled() throws {
        // -- Arrange --
        sut.startSession()
        let event = TestData.event
        event.level = .error
        event.exceptions = [TestData.exception]

        // -- Act --
        sut.captureNonTerminating(SentryEnvelope(event: event))

        // -- Assert --
        try assertSessionWithIncrementedErrorCountedAdded()
        let session = try XCTUnwrap(sut.session)
        XCTAssertFalse(session.pendingUnhandled)
        XCTAssertEqual(SentrySessionStatus.ok, session.status)

        let persistedSession = try XCTUnwrap(fixture.fileManager.readCurrentSession())
        XCTAssertEqual(1, persistedSession.errors)
        XCTAssertFalse(persistedSession.pendingUnhandled)
    }

    func testCaptureNonTerminating_whenHandledExceptionAndSessionEnds_shouldEndSessionAsExited() throws {
        // -- Arrange --
        sut.startSession()
        let event = TestData.event
        event.level = .error
        event.exceptions = [TestData.exception]
        sut.captureNonTerminating(SentryEnvelope(event: event))

        // -- Act --
        sut.endSession()

        // -- Assert --
        let endedSession = try XCTUnwrap(fixture.client.captureSessionInvocations.last)
        XCTAssertEqual(SentrySessionStatus.exited, endedSession.status)
    }

    func testCaptureNonTerminating_whenWarningLevel_shouldSendOriginalEnvelope() throws {
        // -- Arrange --
        sut.startSession()
        let event = TestData.event
        event.level = .warning

        // -- Act --
        sut.captureNonTerminating(SentryEnvelope(event: event))

        // -- Assert --
        try assertNoSessionAddedToCapturedEnvelope()
        XCTAssertFalse(try XCTUnwrap(sut.session).pendingUnhandled)
    }

    func testCaptureNonTerminating_whenNoSessionStarted_shouldSendOriginalEnvelope() throws {
        // -- Arrange --
        let envelope = givenUnhandledExceptionEnvelope()

        // -- Act --
        sut.captureNonTerminating(envelope)

        // -- Assert --
        try assertNoSessionAddedToCapturedEnvelope()
        XCTAssertIdentical(envelope, fixture.client.captureEnvelopeInvocations.first)
    }

    func testCaptureNonTerminating_whenClientNil_shouldNotCaptureEnvelope() {
        // -- Arrange --
        sut.bindClient(nil)

        // -- Act --
        sut.captureNonTerminating(givenUnhandledExceptionEnvelope())

        // -- Assert --
        assertNoEnvelopesCaptured()
    }

    func testCaptureNonTerminating_whenPendingSessionCached_shouldCloseCachedSessionAsUnhandled() throws {
        // -- Arrange --
        sut.startSession()
        sut.captureNonTerminating(givenUnhandledExceptionEnvelope())
        // Simulate a new launch by dropping the in-memory session, keeping only the persisted one.
        sut.session = nil

        // -- Act --
        sut.closeCachedSession(withTimestamp: fixture.currentDateProvider.date())

        // -- Assert --
        let closedSession = try XCTUnwrap(fixture.client.captureSessionInvocations.last)
        XCTAssertEqual(SentrySessionStatus.unhandled, closedSession.status)
    }

    func testCaptureNonTerminating_whenPendingSessionCachedWithoutTimestamp_shouldCloseCachedSessionAsAbnormal() throws {
        // -- Arrange --
        sut.startSession()
        sut.captureNonTerminating(givenUnhandledExceptionEnvelope())
        sut.session = nil

        // -- Act --
        sut.closeCachedSession(withTimestamp: nil)

        // -- Assert --
        let closedSession = try XCTUnwrap(fixture.client.captureSessionInvocations.last)
        XCTAssertEqual(SentrySessionStatus.abnormal, closedSession.status)
    }

    // MARK: - updateSessionForDroppedEventNonTerminating

    func testUpdateSessionForDroppedEventNonTerminating_whenUnhandled_shouldKeepSessionOkAndNotCaptureEnvelope() throws {
        // -- Arrange --
        sut.startSession()
        let sessionIdBefore = try XCTUnwrap(sut.session?.sessionId)

        // -- Act --
        sut.updateSessionForDroppedEventNonTerminating(unhandled: true)

        // -- Assert --
        let session = try XCTUnwrap(sut.session)
        XCTAssertEqual(SentrySessionStatus.ok, session.status)
        XCTAssertTrue(session.pendingUnhandled)
        XCTAssertEqual(1, session.errors)
        XCTAssertEqual(sessionIdBefore, session.sessionId)
        assertNoEnvelopesCaptured()
    }

    func testUpdateSessionForDroppedEventNonTerminating_whenHandled_shouldIncrementErrorsAndNotCaptureEnvelope() throws {
        // -- Arrange --
        sut.startSession()

        // -- Act --
        sut.updateSessionForDroppedEventNonTerminating(unhandled: false)

        // -- Assert --
        let session = try XCTUnwrap(sut.session)
        XCTAssertFalse(session.pendingUnhandled)
        XCTAssertEqual(SentrySessionStatus.ok, session.status)
        XCTAssertEqual(1, session.errors)
        assertNoEnvelopesCaptured()
    }

    func testUpdateSessionForDroppedEventNonTerminating_whenNoSessionStarted_shouldNotCaptureEnvelope() {
        // -- Act --
        sut.updateSessionForDroppedEventNonTerminating(unhandled: true)

        // -- Assert --
        XCTAssertNil(sut.session)
        assertNoEnvelopesCaptured()
    }
    
#if os(iOS) || os(tvOS)
    func test_reportFullyDisplayed_enableTimeToFullDisplay_YES() {
        // -- Arrange --
        let sut = fixture.getSut(fixture.options)
        
        let testTTDTracker = TestTimeToDisplayTracker(waitForFullDisplay: true)
        
        let performanceTracker = Dynamic(SentryDependencyContainer.sharedInstance().uiViewControllerPerformanceTracker)
        Dynamic(performanceTracker.helper).currentTTDTracker = testTTDTracker

        // -- Act --
        sut.reportFullyDisplayed()
        
        // -- Assert --
        XCTAssertTrue(testTTDTracker.registerFullDisplayCalled)
    }
    
    func test_reportFullyDisplayed_enableTimeToFullDisplay_NO() {
        // -- Arrange --
        let sut = fixture.getSut(fixture.options)
        
        let testTTDTracker = TestTimeToDisplayTracker(waitForFullDisplay: false)
        
        let performanceTracker = Dynamic(SentryDependencyContainer.sharedInstance().uiViewControllerPerformanceTracker)
        performanceTracker.currentTTDTracker = testTTDTracker
        
        // -- Act --
        sut.reportFullyDisplayed()
        
        // -- Assert --
        XCTAssertFalse(testTTDTracker.registerFullDisplayCalled)
    }
#endif
    
    func testStartTransaction_WhenSamplerNil_NotSampled() {
        assertSampler(expected: .no) { options in
            options.tracesSampleRate = 0.49
            options.tracesSampler = { _ in return nil }
        }
    }
    
    func testStartTransaction_WhenSamplerNil_Sampled() {
        assertSampler(expected: .yes) { options in
            options.tracesSampleRate = 0.50
            options.tracesSampler = { _ in return nil }
        }
    }
    
    private func addBreadcrumbThroughConfigureScope(_ hub: SentryHubInternal) {
        hub.configureScope({ scope in
            scope.addBreadcrumb(self.fixture.crumb)
        })
    }

    private func featureFlagValues(from scope: Scope) throws -> [[String: Any]] {
        let context = try XCTUnwrap(scope.serialize()["context"] as? [String: Any])
        let flags = try XCTUnwrap(context["flags"] as? [String: Any])
        return try XCTUnwrap(flags["values"] as? [[String: Any]])
    }
    
    func testAddIntegration() {
        let oldOutput = SentrySDKLog.getLogOutput()
        defer {
            SentrySDKLog.setOutput(oldOutput)
        }
        let logOutput = TestLogOutput()
        SentrySDKLog.setLogOutput(logOutput)
        SentrySDKLog.configureLog(true, diagnosticLevel: .debug)
        
        let sut = fixture.getSut()

        sut.addInstalledIntegration(EmptyIntegration(), name: "MyIntegrationName")
        
        let logs = logOutput.loggedMessages.joined()
        XCTAssertTrue(logs.contains("Integration installed: MyIntegrationName"), "Should log when MyIntegrationName is installed")
        XCTAssertTrue(sut.hasIntegration("MyIntegrationName"))
        XCTAssertNotNil(sut.getInstalledIntegration(EmptyIntegration.self))
    }
    
    func testModifyIntegrationsConcurrently() {
        
        let sut = fixture.getSut()
        
        let outerLoopAmount = 10
        let innerLoopAmount = 100
        
        let queue = fixture.queue

        let expectation = XCTestExpectation(description: "Installing integrations concurrently")
        expectation.expectedFulfillmentCount = outerLoopAmount

        for i in 0..<outerLoopAmount {
            queue.async {
                for j in 0..<innerLoopAmount {
                    let integrationName = "Integration\(i)\(j)"
                    sut.addInstalledIntegration(EmptyIntegration(), name: integrationName)
                    XCTAssertTrue(sut.hasIntegration(integrationName))
                    XCTAssertNotNil(sut.getInstalledIntegration(EmptyIntegration.self))
                }
                expectation.fulfill()
            }
        }

        wait(for: [expectation], timeout: 5.0)

        XCTAssertEqual(innerLoopAmount * outerLoopAmount, sut.installedIntegrations().count)
        XCTAssertEqual(innerLoopAmount * outerLoopAmount, sut.installedIntegrationNames().count)
        
    }
    
    /**
     * This test only ensures concurrent modifications don't crash.
     */
    func testModifyIntegrationsConcurrently_NoCrash() {
        let sut = fixture.getSut()
        
        let queue = fixture.queue

        let loopCount = 1_000
        let expectation = XCTestExpectation(description: "Installing integrations concurrently")
        expectation.expectedFulfillmentCount = loopCount

        for i in 0..<loopCount {

            queue.async {
                for j in 0..<10 {
                    let integrationName = "Integration\(i)\(j)"
                    sut.addInstalledIntegration(EmptyIntegration(), name: integrationName)
                    sut.hasIntegration(integrationName)
                    sut.isIntegrationInstalled(EmptyIntegration.self)
                    sut.getInstalledIntegration(EmptyIntegration.self)
                }
                XCTAssertLessThanOrEqual(0, sut.installedIntegrations().count)
                sut.installedIntegrations().forEach { XCTAssertNotNil($0) }
                
                XCTAssertLessThanOrEqual(0, sut.installedIntegrationNames().count)
                sut.installedIntegrationNames().forEach { XCTAssertNotNil($0) }
                sut.removeAllIntegrations()
                
                expectation.fulfill()
            }
        }
        
        wait(for: [expectation], timeout: 5.0)
    }
    
    func testGetInstalledIntegration() {
        let integration = EmptyIntegration()
        sut.addInstalledIntegration(integration, name: "EmptyIntegration")
        
        let installedIntegration = sut.getInstalledIntegration(EmptyIntegration.self) as? NSObject
        
        XCTAssertIdentical(integration, installedIntegration)
    }
    
    func testGetInstalledIntegration_ReturnsNilIfNotFound() {
        let integration = EmptyIntegration()
        sut.addInstalledIntegration(integration, name: "EmptyIntegration")
        
        XCTAssertNil(sut.getInstalledIntegration(SentryHangTrackerIntegrationObjC.self))
    }
    
    func testEventContainsOnlyHandledErrors() {
        let sut = fixture.getSut()
        XCTAssertFalse(sut.eventContainsOnlyHandledErrors(["exception":
                                                            ["values":
                                                                [["mechanism": ["handled": false]]]
                                                            ]
                                                          ]))
        
        XCTAssertTrue(sut.eventContainsOnlyHandledErrors(["exception":
                                                            ["values":
                                                                [["mechanism": ["handled": true]],
                                                                 ["mechanism": ["handled": true]]]
                                                            ]
                                                         ]))
        
        XCTAssertFalse(sut.eventContainsOnlyHandledErrors(["exception":
                                                            ["values":
                                                                [["mechanism": ["handled": true]],
                                                                 ["mechanism": ["handled": false]]]
                                                            ]
                                                          ]))
        
        XCTAssertTrue(sut.eventContainsOnlyHandledErrors(["exception":
                                                            ["values":
                                                                [["mechanism": ["handled": true]],
                                                                 ["mechanism": ["other-key": false]]]
                                                            ]
                                                         ]))
    }

    func testBindClient_SetsSessionDelegate() throws {
        // Arrange
        let sut = fixture.getSut()
        let currentClient = fixture.client
        let newClient = SentryClientInternal(options: fixture.options)

        // Act
        sut.bindClient(newClient)

        // Assert
        XCTAssertNil(currentClient.sessionDelegate)
        // We only assert if it's not nil for a safety check. Other unit tests validate the correctness of the delegate methods.
        XCTAssertNotNil(newClient?.sessionDelegate)
    }

    func testBindNilClient_SetsSessionDelegateToNil() {
        // Arrange
        let sut = fixture.getSut()
        let client = fixture.client

        // Act
        sut.bindClient(nil)

        // Assert
        XCTAssertNil(client.sessionDelegate)
    }

    private func captureEventEnvelope(level: SentryLevel) {
        let event = TestData.event
        event.level = level
        sut.capture(SentryEnvelope(event: event))
    }

    private func givenUnhandledExceptionEnvelope() -> SentryEnvelope {
        let event = TestData.event
        event.level = .error
        event.exceptions = [TestData.exception]
        event.exceptions?.first?.mechanism?.handled = false
        return SentryEnvelope(event: event)
    }

    private func captureFatalEventWithoutExceptionMechanism() throws {
        let event = TestData.event
        event.level = SentryLevel.fatal
        try XCTUnwrap(event.exceptions?.first).mechanism = nil
        sut.capture(SentryEnvelope(event: event))
    }
    
    private func givenCrashedSession() {
        fixture.crashReporterState.internalCrashedLastLaunch = true
        fixture.fileManager.storeCrashedSession(fixture.crashedSession)
        sut.closeCachedSession(withTimestamp: fixture.currentDateProvider.date())
        sut.startSession()
    }
    
    private func givenAbnormalSession() {
        fixture.fileManager.storeAbnormalSession(fixture.abnormalSession)
        sut.closeCachedSession(withTimestamp: fixture.currentDateProvider.date())
        sut.startSession()
    }
    
    private func givenAutoSessionTrackingDisabled() {
        let options = fixture.options
        options.enableAutoSessionTracking = false
        sut = fixture.getSut(options)
    }
    
    private func givenEnvelopeWithModifiedEvent(modifyEventDict: (inout [String: Any]) -> Void) throws -> SentryEnvelope {
        let event = TestData.event
        let envelopeItem = SentryEnvelopeItem(event: event)
        var eventDict = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(envelopeItem.data)) as? [String: Any])
        
        modifyEventDict(&eventDict)
        
        let eventData = try JSONSerialization.data(withJSONObject: eventDict)
        return SentryEnvelope(header: SentryEnvelopeHeader(id: event.eventId, traceContext: nil), items: [SentryEnvelopeItem(header: envelopeItem.header, data: eventData)])
    }
    
    private func advanceTime(bySeconds: TimeInterval) {
        fixture.currentDateProvider.setDate(date: fixture.currentDateProvider.date().addingTimeInterval(bySeconds))
    }
    
    private func assert(withScopeBreadcrumbsCount count: Int, with hub: SentryHubInternal) {
        let scopeBreadcrumbs = hub.scope.serialize()["breadcrumbs"] as? [AnyHashable]
        XCTAssertNotNil(scopeBreadcrumbs)
        XCTAssertEqual(scopeBreadcrumbs?.count, count)
    }
    
    private func assertSessionDeleted() {
        XCTAssertNil(fixture.fileManager.readCurrentSession())
    }
    
    private func assertNoCrashedSessionSent() {
        XCTAssertFalse(fixture.client.captureSessionInvocations.invocations.contains(where: { session in
            return session.status == SentrySessionStatus.crashed
        }))
    }
    
    private func assertNoAbnormalSessionSent() {
        XCTAssertFalse(fixture.client.captureSessionInvocations.invocations.contains(where: { session in
            return session.status == SentrySessionStatus.abnormal
        }))
    }
    
    private func assertNoEventsSent() {
        XCTAssertEqual(0, fixture.client.captureEventInvocations.count)
        XCTAssertEqual(0, fixture.client.captureFatalEventWithSessionInvocations.count)
        XCTAssertEqual(0, fixture.client.captureFatalEventInvocations.count)
    }
    
    private func assertEventSent() {
        let arguments = fixture.client.captureEventWithScopeInvocations
        XCTAssertEqual(1, arguments.count)
        XCTAssertEqual(fixture.event, arguments.first?.event)
        XCTAssertFalse(arguments.first?.event.isFatalEvent ?? true)
    }
    
    private func assertFatalEventSent() {
        let arguments = fixture.client.captureFatalEventInvocations
        XCTAssertEqual(1, arguments.count)
        XCTAssertEqual(fixture.event, arguments.first?.event)
        XCTAssertTrue(arguments.first?.event.isFatalEvent ?? false)
    }
    
    private func assertEventSentWithSession(scopeEnvironment: String, sessionStatus: SentrySessionStatus = .crashed, abnormalMechanism: String? = nil) {
        let arguments = fixture.client.captureFatalEventWithSessionInvocations
        XCTAssertEqual(1, arguments.count)
        
        let argument = arguments.first
        XCTAssertEqual(fixture.event, argument?.event)
        
        let session = argument?.session
        XCTAssertEqual(fixture.currentDateProvider.date(), session?.timestamp)
        XCTAssertEqual(sessionStatus, session?.status)
        XCTAssertEqual(abnormalMechanism, session?.abnormalMechanism)
        XCTAssertEqual(fixture.options.environment, session?.environment)
    }
    
    private func assertSessionWithIncrementedErrorCountedAdded() throws {
        XCTAssertEqual(1, fixture.client.captureEnvelopeInvocations.count)
        let envelope = try XCTUnwrap(fixture.client.captureEnvelopeInvocations.first)
        XCTAssertEqual(2, envelope.items.count)
        let session = SentrySerializationSwift.session(with: try XCTUnwrap(XCTUnwrap(envelope.items.element(at: 1)).data))
        XCTAssertEqual(1, session?.errors)
    }
    
    private func assertNoSessionAddedToCapturedEnvelope() throws {
        XCTAssertEqual(1, fixture.client.captureEnvelopeInvocations.count)
        let envelope = try XCTUnwrap(fixture.client.captureEnvelopeInvocations.first)
        XCTAssertEqual(1, envelope.items.count)
    }
    
    private func assertNoEnvelopesCaptured() {
        XCTAssertEqual(0, fixture.client.captureEnvelopeInvocations.count)
    }
    
    private func assertSampler(expected: SentrySampleDecision, options: (Options) -> Void) {
        options(fixture.options)
        
        let hub = fixture.getSut()
        let span = hub.startTransaction(name: fixture.transactionName, operation: fixture.transactionOperation)
        
        XCTAssertEqual(expected, span.sampled)
    }
    
#if canImport(UIKit) && !SENTRY_NO_UI_FRAMEWORK
#if os(iOS) || os(tvOS)
    func testGetSessionReplayId_ReturnsNilWhenIntegrationNotInstalled() {
        let result = sut.getSessionReplayId()
        XCTAssertNil(result)
    }
    
    func testGetSessionReplayId_ReturnsNilWhenSessionReplayIsNil() throws {
        let options = Options()
        options.sessionReplay.sessionSampleRate = 1.0
        let integration = try XCTUnwrap(SentrySessionReplayIntegration(with: options, dependencies: SentryDependencyContainer.sharedInstance()))
        integration.addItselfToSentryHub(hub: sut)
        
        let result = sut.getSessionReplayId()
        
        XCTAssertNil(result)
    }
    
    func testGetSessionReplayId_ReturnsNilWhenSessionReplayIdIsNil() throws {
        let options = Options()
        options.sessionReplay.sessionSampleRate = 1.0
        let integration = try XCTUnwrap(SentrySessionReplayIntegration(with: options, dependencies: SentryDependencyContainer.sharedInstance()))
        let mockSessionReplay = createMockSessionReplay()
        Dynamic(integration).sessionReplay = mockSessionReplay
        integration.addItselfToSentryHub(hub: sut)
        
        let result = sut.getSessionReplayId()
        
        XCTAssertNil(result)
    }
    
    func testGetSessionReplayId_ReturnsIdStringWhenSessionReplayIdExists() throws {
        let options = Options()
        options.sessionReplay.sessionSampleRate = 1.0
        let integration = try XCTUnwrap(SentrySessionReplayIntegration(with: options, dependencies: SentryDependencyContainer.sharedInstance()))
        let mockSessionReplay = createMockSessionReplay()
        let rootView = UIView()
        mockSessionReplay.start(rootView: rootView, fullSession: true)
        
        integration.sessionReplay = mockSessionReplay
        integration.addItselfToSentryHub(hub: sut)
        
        let result = sut.getSessionReplayId()
        
        XCTAssertNotNil(result)
        XCTAssertEqual(result, mockSessionReplay.sessionReplayId?.sentryIdString)
    }
    
    private func createMockSessionReplay() -> MockSentrySessionReplay {
        return MockSentrySessionReplay()
    }
    
    private class MockSentrySessionReplay: SentrySessionReplay {
        init() {
            super.init(
                replayOptions: SentryReplayOptions(sessionSampleRate: 0, onErrorSampleRate: 0),
                replayFolderPath: FileManager.default.temporaryDirectory,
                screenshotProvider: MockScreenshotProvider(),
                replayMaker: MockReplayMaker(),
                breadcrumbConverter: SentrySRDefaultBreadcrumbConverter(),
                touchTracker: nil,
                dateProvider: TestCurrentDateProvider(),
                delegate: MockReplayDelegate(),
                captureScheduler: DefaultSentrySessionReplayRunLoopCaptureScheduler()
            )
        }
    }
#endif
#endif
}

#if os(iOS) || os(tvOS)
class TestTimeToDisplayTracker: SentryTimeToDisplayTracker {
    
    init(waitForFullDisplay: Bool = false) {
        super.init(name: "UIViewController", waitForFullDisplay: waitForFullDisplay, dispatchQueueWrapper: SentryDispatchQueueWrapper())
    }
    
    var registerFullDisplayCalled = false
    override func reportFullyDisplayed() {
        registerFullDisplayCalled = true
    }
}
#endif

#if canImport(UIKit) && !SENTRY_NO_UI_FRAMEWORK
#if os(iOS) || os(tvOS)
private class MockScreenshotProvider: NSObject, SentryViewScreenshotProvider {
    func image(view: UIView, onComplete: @escaping ScreenshotCallback) {
        onComplete(UIImage())
    }
}

private class MockReplayDelegate: NSObject, SentrySessionReplayDelegate {
    func sessionReplayShouldCaptureReplayForError() -> Bool { return true }
    func sessionReplayNewSegment(replayEvent: SentryReplayEvent, replayRecording: SentryReplayRecording, videoUrl: URL) {}
    func sessionReplayStarted(replayId: SentryId) {}
    func sessionReplayEnded() {}
    func breadcrumbsForSessionReplay() -> [Breadcrumb] { return [] }
    func currentScreenNameForSessionReplay() -> String? { return nil }
}

private class MockReplayMaker: NSObject, SentryReplayVideoMaker {
    func createVideoInBackgroundWith(beginning: Date, end: Date, completion: @escaping ([SentryVideoInfo]) -> Void) {}
    func createVideoWith(beginning: Date, end: Date) -> [SentryVideoInfo] { return [] }
    func addFrameAsync(timestamp: Date, maskedViewImage: UIImage, forScreen: String?) {}
    func releaseFramesUntil(_ date: Date) {}
}
#endif
#endif
