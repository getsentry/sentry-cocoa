@_spi(Private) import SentryTestUtils
#if SWIFT_PACKAGE && !SDK_V10
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import _SentryPrivate
import XCTest

extension SentryClientInternal {
    convenience init(options: Options, fileManager: SentryFileManager) {
        let transports = TransportInitializer.initTransports(options, dateProvider: SentryDependencyContainer.sharedInstance().dateProvider, sentryFileManager: fileManager, rateLimits: SentryDependencyContainer.sharedInstance().rateLimits, reachability: TestSentryReachability())

        let transportAdapter = SentryTransportAdapter(transports: transports, options: options)

        self.init(
            options: options,
            dateProvider: SentryDependencyContainer.sharedInstance().dateProvider,
            transportAdapter: transportAdapter,
            fileManager: fileManager,
            threadInspector: SentryDefaultThreadInspector(options: options),
            debugImageProvider: SentryDependencyContainer.sharedInstance().debugImageProvider,
            random: SentryDependencyContainer.sharedInstance().random,
            locale: Locale.autoupdatingCurrent,
            timezone: Calendar.autoupdatingCurrent.timeZone,
            eventContextEnricher: TestEventContextEnricher(),
            binaryImageCache: SentryDependencyContainer.sharedInstance().binaryImageCache,
            dispatchQueueWrapper: TestSentryDispatchQueueWrapper()
        )
    }
}

// swiftlint:disable file_length
// swiftlint:disable type_body_length
// We are aware that the client has a lot of logic and we should maybe
// move some of it to other classes.
final class SentryClientTests: XCTestCase {

    private static let dsn = TestConstants.dsnAsString(username: "SentryClientTest")

    private class Fixture {
        let transport: TestTransport
        let transportAdapter: TestTransportAdapter

        let dateProvider = TestCurrentDateProvider()
        let debugImageProvider = TestDebugImageProvider()
        let threadInspector = TestDefaultThreadInspector.instance

        let session: SentrySession
        let event: Event
        let environment = "Environment"
        let messageAsString = "message"
        let message: SentryMessage

        let user: User
        let fileManager: TestFileManager
        let random = TestRandom(value: 1.0)

        let trace = SentryTracer(transactionContext: TransactionContext(name: "SomeTransaction", operation: "SomeOperation"), hub: nil)
        let transaction: Transaction
        let memoryMetricsProvider = TestSentryMemoryMetricsProvider()
        #if os(iOS)
        let deviceWrapper = TestSentryUIDeviceWrapper()
        #endif // os(iOS)
        let processWrapper = MockSentryProcessInfo()
        let extraContentProvider: SentryExtraContextProvider
        let locale = Locale(identifier: "en_US")
        let timezone = TimeZone(identifier: "Europe/Vienna") ?? TimeZone(secondsFromGMT: 3_600) ?? .current
        let queue = DispatchQueue(label: "SentryHubTests", qos: .utility, attributes: [.concurrent])
        let dispatchQueue = TestSentryDispatchQueueWrapper()

        let feedback = SentryFeedback(message: "A test message", name: "Abe Tester", email: "abe.tester@sentry.io", source: .custom, associatedEventId: SentryId())

        let eventContextEnricher = TestEventContextEnricher()
        let notificationCenter = TestNSNotificationCenterWrapper()

        init() throws {
            session = SentrySession(releaseName: "release", distinctId: "some-id")
            session.incrementErrors()

            message = SentryMessage(formatted: messageAsString)

            event = Event()
            event.message = message

            user = User()
            user.email = "someone@sentry.io"
            user.ipAddress = "127.0.0.1"

            let options = Options()
            options.dsn = SentryClientTests.dsn
            fileManager = try XCTUnwrap(
                TestFileManager(
                    options: options,
                    dateProvider: self.dateProvider,
                    dispatchQueueWrapper: self.dispatchQueue
                )
            )

            transaction = Transaction(trace: trace, children: [])

            transport = TestTransport()
            transportAdapter = TestTransportAdapter(transports: [transport], options: options)

            memoryMetricsProvider.freeMemorySize = 123_456
            memoryMetricsProvider.appMemorySize = 234_567

            debugImageProvider.debugImages = [TestData.debugImage]

#if os(iOS) && !targetEnvironment(macCatalyst)
            extraContentProvider = SentryExtraContextProvider(memoryMetricsProvider: memoryMetricsProvider, processInfoWrapper: processWrapper, deviceWrapper: deviceWrapper, hingeObserver: TestSentryHingeObserver(), reachability: TestSentryReachability())
#elseif os(iOS)
            extraContentProvider = SentryExtraContextProvider(memoryMetricsProvider: memoryMetricsProvider, processInfoWrapper: processWrapper, deviceWrapper: deviceWrapper, reachability: TestSentryReachability())
            #else
            extraContentProvider = SentryExtraContextProvider(memoryMetricsProvider: memoryMetricsProvider, processInfoWrapper: processWrapper, reachability: TestSentryReachability())
#endif // os(iOS)
            SentryDependencyContainer.sharedInstance().extraContextProvider = extraContentProvider
        }

        func getSut(configureOptions: (Options) -> Void = { _ in }) -> SentryClientInternal {
            let options = Options()
            options.dsn = SentryClientTests.dsn
            options.removeAllIntegrations()
            #if !SDK_V10
            options.enableLogs = true
            #endif // !SDK_V10
            configureOptions(options)

            return SentryClientInternal(
                options: options,
                dateProvider: dateProvider,
                transportAdapter: transportAdapter,
                fileManager: fileManager,
                threadInspector: threadInspector,
                debugImageProvider: debugImageProvider,
                random: random,
                locale: locale,
                timezone: timezone,
                eventContextEnricher: eventContextEnricher,
                binaryImageCache: SentryDependencyContainer.sharedInstance().binaryImageCache,
                dispatchQueueWrapper: dispatchQueue
            )
        }

        func getSutWithNoDsn() -> SentryClientInternal {
            getSut(configureOptions: { options in
                options.parsedDsn = nil
            })
        }

        func getSutDisabledSdk() -> SentryClientInternal {
            getSut(configureOptions: { options in
                options.enabled = false
            })
        }

        var scope: Scope {
            let scope = Scope()
            scope.setEnvironment(environment)
            scope.setTag(value: "value", key: "key")
            scope.addAttachment(TestData.dataAttachment)
            scope.setContext(value: [SentryDeviceContextFreeMemoryKey: 2_000], key: "device")
            return scope
        }

        var eventWithCrash: Event {
            let event = TestData.event
            event.level = .fatal
            let exception = Exception(value: "value", type: "type")
            let mechanism = Mechanism(type: "mechanism")
            mechanism.handled = false
            exception.mechanism = mechanism
            event.exceptions = [exception]
            return event
        }
    }

    private let error = NSError(domain: "domain", code: -20, userInfo: [NSLocalizedDescriptionKey: "Object does not exist"])

    private let exception = NSException(name: NSExceptionName("My Custom exception"), reason: "User clicked the button", userInfo: nil)

    private var fixture: Fixture!

    override func setUpWithError() throws {
        try super.setUpWithError()
        fixture = try Fixture()
        fixture.fileManager.deleteAllEnvelopes()
    }

    override func tearDown() {
        super.tearDown()
        // swiftlint:disable:next avoid_clear_test_state - just disabled to allow adding the SwiftLint rule. Please double check if you can remove this when touching this.
        clearTestState()
    }

    func testInit_CallsDeleteOldEnvelopeItemsInvocations() throws {
        _ = SentryClientInternal(options: Options(), fileManager: fixture.fileManager)

        XCTAssertEqual(1, fixture.fileManager.deleteOldEnvelopeItemsInvocations.count)
    }

    func testInitCachesInstallationIDAsync() throws {
        let dispatchQueue = fixture.dispatchQueue
        SentryDependencyContainer.sharedInstance().dispatchQueueWrapper = fixture.dispatchQueue

        let options = Options()
        options.dsn = SentryClientTests.dsn
        // We have to put our cache into a subfolder of the default path, because on macOS we can't delete the default cache folder
        options.cacheDirectoryPath = "\(options.cacheDirectoryPath)/cache"
        _ = SentryClient(options: options)

        // The invocations count must be two:
        // - SentryFileManager.deleteOldEnvelopeItems()
        // - SentryInstallation.cacheIDAsyncWithCacheDirectoryPath(cacheDirectoryPath:)
        XCTAssertEqual(dispatchQueue.dispatchAsyncInvocations.count, 2)

        let nonCachedID = SentryInstallation.idNonCached(withCacheDirectoryPath: options.cacheDirectoryPath)

        // We remove the file containing the installation ID, but the cached ID is still in memory
        try FileManager().removeItem(atPath: options.cacheDirectoryPath)

        let cachedID = SentryInstallation.id(withCacheDirectoryPath: options.cacheDirectoryPath)

        XCTAssertEqual(cachedID, nonCachedID)
    }

    func testInit_WhenUsingStandaloneClient_shouldStartBinaryImageCache() throws {
        SentryDependencyContainer.sharedInstance().binaryImageCache.stop()
#if !SDK_V10
        sentrycrashbic_useFreshTestCacheState()
#endif
        defer {
            SentryDependencyContainer.sharedInstance().binaryImageCache.stop()
#if !SDK_V10
            sentrycrashbic_useDefaultCacheState()
#endif
        }

        XCTAssertNil(SentryDependencyContainer.sharedInstance().binaryImageCache.cache)

        let options = Options()
        options.dsn = SentryClientTests.dsn
        _ = SentryClient(options: options)

        let cache = try XCTUnwrap(SentryDependencyContainer.sharedInstance().binaryImageCache.cache)
        XCTAssertGreaterThan(cache.count, 0)
    }

    func testClientIsEnabled() {
        XCTAssertTrue(fixture.getSut().isEnabled)
    }

    func testCaptureMessage() throws {
        let eventId = fixture.getSut().capture(message: fixture.messageAsString)

        eventId.assertIsNotEmpty()
        let actual = try lastSentEvent()
        XCTAssertEqual(SentryLevel.info, actual.level)
        XCTAssertEqual(fixture.message, actual.message)

        assertValidDebugMeta(actual: actual.debugMeta, forThreads: actual.threads)
        assertValidThreads(actual: actual.threads)
    }

    func testCaptureMessageWithoutStacktrace() throws {
        let eventId = fixture.getSut(configureOptions: { options in
            options.attachStacktrace = false
        }).capture(message: fixture.messageAsString)

        eventId.assertIsNotEmpty()
        let actual = try lastSentEvent()
        XCTAssertEqual(SentryLevel.info, actual.level)
        XCTAssertEqual(fixture.message, actual.message)
        XCTAssertNil(actual.debugMeta)
        XCTAssertNil(actual.threads)
        XCTAssertNotNil(actual.dist)
    }

    func testCaptureEvent() throws {
        let event = Event(level: SentryLevel.warning)
        event.message = fixture.message
        let scope = Scope()
        let expectedTags = ["tagKey": "tagValue"]
        scope.setTags(expectedTags)

        let eventId = fixture.getSut().capture(event: event, scope: scope)

        eventId.assertIsNotEmpty()
        let actual = try lastSentEvent()
        XCTAssertEqual(event.level, actual.level)
        XCTAssertEqual(event.message, actual.message)
        XCTAssertNotNil(actual.debugMeta)
        XCTAssertNotNil(actual.threads)

        XCTAssertNotNil(actual.tags)
        if let actualTags = actual.tags {
            XCTAssertEqual(expectedTags, actualTags)
        }
    }

    func testCaptureEventWithScope_SerializedTagsAndExtraShouldMatch() throws {
        let event = Event(level: SentryLevel.warning)
        event.message = fixture.message
        let scope = Scope()
        let expectedTags = ["tagKey": "tagValue"]
        let expectedExtra = ["extraKey": "extraValue"]
        scope.setTags(expectedTags)
        scope.setExtras(expectedExtra)

        let eventId = fixture.getSut().capture(event: event, scope: scope)

        eventId.assertIsNotEmpty()
        let actual = try lastSentEvent()
        let serializedEvent = actual.serialize()
        let tags = try XCTUnwrap(serializedEvent["tags"] as? [String: String])
        let extra = try XCTUnwrap(serializedEvent["extra"] as? [String: String])
        XCTAssertEqual(expectedTags, tags)
        XCTAssertEqual(expectedExtra, extra)
    }

    func testCaptureMessage_whenScopeHasFeatureFlags_shouldIncludeFlags() throws {
        let scope = Scope()
        scope.addFeatureFlag(name: "checkout", result: true)

        let eventId = fixture.getSut().capture(message: fixture.messageAsString, scope: scope)

        eventId.assertIsNotEmpty()
        try assertFeatureFlags(on: lastSentEvent())
    }

    func testCaptureError_whenScopeHasFeatureFlags_shouldIncludeFlags() throws {
        let scope = Scope()
        scope.addFeatureFlag(name: "checkout", result: true)

        let eventId = fixture.getSut().capture(error: error, scope: scope)

        eventId.assertIsNotEmpty()
        try assertFeatureFlags(on: lastSentEvent())
    }

    func testCaptureException_whenScopeHasFeatureFlags_shouldIncludeFlags() throws {
        let scope = Scope()
        scope.addFeatureFlag(name: "checkout", result: true)

        let eventId = fixture.getSut().capture(exception: exception, scope: scope)

        eventId.assertIsNotEmpty()
        try assertFeatureFlags(on: lastSentEvent())
    }

    func testCaptureEventTypeTransactionDoesNotIncludeThreadAndDebugMeta() throws {
        let event = Event(level: SentryLevel.warning)
        event.message = fixture.message
        event.type = SentryEnvelopeItemTypes.transaction
        let scope = Scope()
        let expectedTags = ["tagKey": "tagValue"]
        scope.setTags(expectedTags)

        let eventId = fixture.getSut().capture(event: event, scope: scope)

        eventId.assertIsNotEmpty()
        let actual = try lastSentEvent()
        XCTAssertEqual(event.level, actual.level)
        XCTAssertEqual(event.message, actual.message)
        XCTAssertNil(actual.debugMeta)
        XCTAssertNil(actual.threads)

        XCTAssertNotNil(actual.tags)
        if let actualTags = actual.tags {
            XCTAssertEqual(expectedTags, actualTags)
        }
    }

    func testCaptureTransaction_whenScopeHasFeatureFlags_shouldExcludeFlags() throws {
        let event = Event(level: SentryLevel.warning)
        event.type = SentryEnvelopeItemTypes.transaction
        let scope = Scope()
        scope.addFeatureFlag(name: "checkout", result: true)

        let eventId = fixture.getSut().capture(event: event, scope: scope)

        eventId.assertIsNotEmpty()
        let actual = try lastSentEvent()
        XCTAssertNil(actual.context?["flags"])
    }

    func testCaptureEventWithException() throws {
        let event = Event()
        event.exceptions = [ Exception(value: "", type: "")]

        fixture.getSut().capture(event: event, scope: fixture.scope)

        let actual = try lastSentEventWithAttachment()
        assertValidDebugMeta(actual: actual.debugMeta, forThreads: event.threads)
        assertValidThreads(actual: actual.threads)
    }

    func testCaptureEventWithNoDsn() {
        let event = Event()

        let eventId = fixture.getSut(configureOptions: { options in
            options.dsn = nil
        }).capture(event: event)

        eventId.assertIsEmpty()
    }

#if os(iOS) || os(tvOS)
    func testCaptureEventWithCurrentScreen() throws {
        let testApplication = TestSentryUIApplication()
        SentryDependencyContainer.sharedInstance().applicationOverride = testApplication
        testApplication._relevantViewControllerNames = ["ClientTestViewController"]

        let event = Event()
        event.exceptions = [ Exception(value: "", type: "")]

        fixture.getSut().capture(event: event, scope: fixture.scope)

        let sentEvent = try lastSentEventWithAttachment()
        let viewName = sentEvent.context?["app"]?["view_names"] as? [String]
        XCTAssertEqual(viewName?.first, "ClientTestViewController")
    }

    func testCaptureEventWithCurrentScreenInTheScope() throws {
        let testApplication = TestSentryUIApplication()
        SentryDependencyContainer.sharedInstance().applicationOverride = testApplication
        testApplication._relevantViewControllerNames = ["ClientTestViewController"]

        let event = Event()
        event.exceptions = [ Exception(value: "", type: "")]

        let scope = fixture.scope
        scope.currentScreen = "TestScreen"

        fixture.getSut().capture(event: event, scope: scope)

        let sentEvent = try lastSentEventWithAttachment()
        let viewName = sentEvent.context?["app"]?["view_names"] as? [String]
        XCTAssertEqual(viewName?.first, "TestScreen")
    }

    // We want the DispatchGroup to timeout and block the main thread. Therefore, we can't use a
    // XCTestExpectation here.
    // swiftlint:disable avoid_dispatch_groups_in_tests
    func testCaptureEventWithNoCurrentScreenMainIsLocked() throws {
        SentryDependencyContainer.sharedInstance().applicationOverride = TestSentryUIApplication()

        let event = Event()
        event.exceptions = [ Exception(value: "", type: "")]

        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            self.fixture.getSut().capture(event: event, scope: self.fixture.scope)
            group.leave()
        }

        // Call group.enter a second time to ensure the main thread is blocked and the call to
        // the main thread for getting the relevantViewControllersNames times out.
        group.enter()

        let _ = group.wait(timeout: .now() + 1)

        let sentEvent = try lastSentEventWithAttachment()
        let viewName = sentEvent.context?["app"]?["view_names"] as? [String]
        XCTAssertNil(viewName)
    }
    // swiftlint:enable avoid_dispatch_groups_in_tests

    func testCaptureTransactionWithScreen() throws {
        let testApplication = TestSentryUIApplication()
        SentryDependencyContainer.sharedInstance().applicationOverride = testApplication
        testApplication._relevantViewControllerNames = ["ClientTestViewController"]
        let tracer = SentryTracer(transactionContext: TransactionContext(operation: "Operation"), hub: nil)
        let event = try XCTUnwrap(Dynamic(tracer).toTransaction() as Transaction?)
        fixture.getSut().capture(event: event, scope: fixture.scope)
        let sentEvent = try lastSentEventWithAttachment()
        let viewName = sentEvent.context?["app"]?["view_names"] as? [String]
        XCTAssertEqual(viewName?.first, "ClientTestViewController")
    }

    func testCaptureTransactionWithScreenInScope() throws {
        SentryDependencyContainer.sharedInstance().applicationOverride = TestSentryUIApplication()
        let scope = fixture.scope
        scope.currentScreen = "TransactionScreen"
        let hub = SentryHubInternal(client: SentryClientInternal(options: Options()), andScope: scope)

        let tracer = SentryTracer(transactionContext: TransactionContext(operation: "Operation"), hub: hub)

        scope.currentScreen = "SecondScreen"
        let event = try XCTUnwrap(Dynamic(tracer).toTransaction() as Transaction?, "Could not get transaction from tracer")
        fixture.getSut().capture(event: event, scope: scope)

        let lastEvent = try lastSentEventWithAttachment()
        let viewName = lastEvent.context?["app"]?["view_names"] as? [String]
        XCTAssertEqual(viewName?.first, "TransactionScreen")
    }

    func testCaptureTransactionWithChangeScreen() throws {
        SentryDependencyContainer.sharedInstance().applicationOverride = TestSentryUIApplication()
        let tracer = SentryTracer(transactionContext: TransactionContext(operation: "Operation"), hub: nil)
        let event = try XCTUnwrap(Dynamic(tracer).toTransaction() as Transaction?)
        event.viewNames = ["AnotherScreen"]
        fixture.getSut().capture(event: event, scope: fixture.scope)
        let sentEvent = try lastSentEventWithAttachment()
        let viewName = sentEvent.context?["app"]?["view_names"] as? [String]
        XCTAssertEqual(viewName?.first, "AnotherScreen")
    }

    func testCaptureTransactionWithoutScreen() throws {
        let testApplication = TestSentryUIApplication()
        SentryDependencyContainer.sharedInstance().applicationOverride = testApplication
        testApplication._relevantViewControllerNames = ["ClientTestViewController"]

        let event = Transaction(trace: SentryTracer(context: SpanContext(operation: "test"), framesTracker: nil), children: [])
        fixture.getSut().capture(event: event, scope: fixture.scope)

        let sentEvent = try lastSentEventWithAttachment()
        let viewName = sentEvent.context?["app"]?["view_names"] as? [String]
        XCTAssertNil(viewName)
    }
#endif

    func test_AttachmentProcessor_CaptureEvent() {
        let sut = fixture.getSut()
        let event = Event()
        let extraAttachment = Attachment(data: Data(), filename: "ExtraAttachment")

        let expectProcessorCall = expectation(description: "Processor Call")
        let processor = TestAttachmentProcessor { atts, e in
            var result = atts
            result.append(extraAttachment)
            XCTAssertEqual(event, e)
            expectProcessorCall.fulfill()
            return result
        }

        sut.addAttachmentProcessor(processor)
        sut.capture(event: event)

        let sentAttachments = fixture.transportAdapter.sendEventWithTraceStateInvocations.first?.attachments ?? []

        wait(for: [expectProcessorCall], timeout: 1)
        XCTAssertEqual(sentAttachments.count, 1)
        XCTAssertEqual(extraAttachment, sentAttachments.first)
    }

    func test_AttachmentProcessor_CaptureError_WithSession() {
        let sut = fixture.getSut()
        let error = NSError(domain: "test", code: -1)
        let extraAttachment = Attachment(data: Data(), filename: "ExtraAttachment")

        let processor = TestAttachmentProcessor { atts, _ in
            var result = atts
            result.append(extraAttachment)
            return result
        }

        sut.addAttachmentProcessor(processor)
        let sessionDelegate = SentryTestSessionDelegate { self.fixture.session }
        sut.sessionDelegate = sessionDelegate
        sut.capture(error: error, scope: Scope())

        let sentAttachments = fixture.transportAdapter.sentEventsWithSessionTraceState.first?.attachments ?? []

        XCTAssertEqual(sentAttachments.count, 1)
        XCTAssertEqual(extraAttachment, sentAttachments.first)
    }

    func test_AttachmentProcessor_CaptureError_WithSession_NoReleaseName() {
        let sut = fixture.getSut()
        let error = NSError(domain: "test", code: -1)
        let extraAttachment = Attachment(data: Data(), filename: "ExtraAttachment")

        let processor = TestAttachmentProcessor { atts, _ in
            var result = atts
            result.append(extraAttachment)
            return result
        }

        sut.addAttachmentProcessor(processor)
        let sessionDelegate = SentryTestSessionDelegate {
            SentrySession(releaseName: "", distinctId: "some-id")
        }
        sut.sessionDelegate = sessionDelegate
        sut.capture(error: error, scope: Scope())

        let sentAttachments = fixture.transportAdapter.sendEventWithTraceStateInvocations.first?.attachments ?? []

        XCTAssertEqual(sentAttachments.count, 1)
        XCTAssertEqual(extraAttachment, sentAttachments.first)
    }

    func test_AttachmentProcessors_Chained_Additive() {
        // -- Arrange --
        let sut = fixture.getSut()
        let event = Event()
        let att1 = Attachment(data: Data("one".utf8), filename: "AttachmentOne")
        let att2 = Attachment(data: Data("two".utf8), filename: "AttachmentTwo")

        let p1 = TestAttachmentProcessor { atts, _ in
            var out = atts
            out.append(att1)
            return out
        }

        let p2 = TestAttachmentProcessor { atts, _ in
            var out = atts
            out.append(att2)
            return out
        }

        // Order matters; second sees the output of the first.
        sut.addAttachmentProcessor(p1)
        sut.addAttachmentProcessor(p2)

        // -- Act --
        sut.capture(event: event)

        // -- Assert --
        let sentAttachments = fixture.transportAdapter.sendEventWithTraceStateInvocations.first?.attachments ?? []
        XCTAssertEqual(sentAttachments.count, 2)
        XCTAssertEqual(sentAttachments.element(at: 0), att1)
        XCTAssertEqual(sentAttachments.element(at: 1), att2)
    }

    func test_AttachmentProcessors_Chained_RemovalThenAdd() {
        // -- Arrange --
        let sut = fixture.getSut()
        let event = Event()

        // Start with one attachment from the scope so the removal has an effect.
        let initial = Attachment(data: Data("init".utf8), filename: "Initial")
        let scope = Scope()
        scope.addAttachment(initial)

        // First processor removes everything.
        let remover = TestAttachmentProcessor { _, _ in
            return []
        }

        // Second processor appends a new one; should not see the removed initial.
        let added = Attachment(data: Data("new".utf8), filename: "AddedAfterRemoval")
        let adder = TestAttachmentProcessor { atts, _ in
            var out = atts
            out.append(added)
            return out
        }

        sut.addAttachmentProcessor(remover)
        sut.addAttachmentProcessor(adder)

        // -- Act --
        sut.capture(event: event, scope: scope)

        // -- Assert --
        let sentAttachments = fixture.transportAdapter.sendEventWithTraceStateInvocations.first?.attachments ?? []
        XCTAssertEqual(sentAttachments.count, 1)
        XCTAssertEqual(sentAttachments.first, added)
    }

    func testAttachmentProcessors_ConcurrentlyAddedAndRemoved_WhileProcessing() {
        // -- Arrange --
        let sut = fixture.getSut()
        let event = Event()
        let processors = (0..<100).map { _ in TestAttachmentProcessor { atts, _ in atts } }
        processors.forEach { sut.addAttachmentProcessor($0) }

        // -- Act --
        // Mutating the processors while another thread iterates over them used to raise
        // NSGenericException (collection was mutated while being enumerated).
        DispatchQueue.concurrentPerform(iterations: 1_000) { i in
            if i.isMultiple(of: 2) {
                let processor = TestAttachmentProcessor { atts, _ in atts }
                sut.addAttachmentProcessor(processor)
                sut.removeAttachmentProcessor(processor)
            } else {
                _ = sut.processAttachments(for: event, attachments: [])
            }
        }

        // -- Assert --
        XCTAssertEqual(sut.attachmentProcessors.count, processors.count)
    }

    func testCaptureEventWithDsnSetAfterwards() {
        let event = Event()

        let sut = fixture.getSut(configureOptions: { options in
            options.dsn = nil
        })

        sut.options.dsn = SentryClientTests.dsn

        let eventId = sut.capture(event: event)
        eventId.assertIsNotEmpty()
    }

    func testCaptureEventWithDebugMeta_KeepsDebugMeta() throws {
        let sut = fixture.getSut(configureOptions: { options in
            options.attachStacktrace = true
        })

        let event = givenEventWithDebugMeta()
        sut.capture(event: event)

        let actual = try lastSentEvent()
        XCTAssertEqual(event.debugMeta, actual.debugMeta)
        assertValidThreads(actual: actual.threads)
    }

    func testCaptureEventWithAttachedThreads_KeepsThreads() throws {
        let sut = fixture.getSut(configureOptions: { options in
            options.attachStacktrace = true
        })

        let event = givenEventWithThreads()
        sut.capture(event: event)

        let actual = try lastSentEvent()
        assertValidDebugMeta(actual: actual.debugMeta, forThreads: event.threads)
        XCTAssertEqual(event.threads, actual.threads)
    }

#if os(iOS) || os(macOS) || os(visionOS)
    func testCaptureEvent_whenHangDecodingFails_shouldSendRawDiagnosticWithoutCurrentStacktrace() throws {
        // -- Arrange --
        let sut = fixture.getSut(configureOptions: { options in
            // A configured report set enables the integration in every SDK version.
            options.experimental.metrickit.enabledDiagnosticReports = [.hang]
            options.enableMetricKitRawPayload = true
            options.attachStacktrace = true
        })
        let hub = SentryHubInternal(client: sut, andScope: Scope(), activeCrashReporterState: TestSentryCrashReporterState(), andDispatchQueue: TestSentryDispatchQueueWrapper())
        SentrySDK.setStart(with: sut.options)
        SentrySDKInternal.setCurrentHub(hub)
        let integration = try XCTUnwrap(SentryMetricKitIntegration(with: sut.options, dependencies: SentryDependencyContainer.sharedInstance()))
        let diagnostic = TestMXHangDiagnostic()
        diagnostic.overrides.callStackTree.overrides.jsonRepresentation = Data(#"{"callStacks":"unexpected"}"#.utf8)
        let rawDiagnostic = Data(#"{"hangDuration":"6.6 sec","callStackTree":{"callStacks":"unexpected"}}"#.utf8)
        diagnostic.overrides.jsonRepresentation = rawDiagnostic
        let payload = TestMXDiagnosticPayload()
        payload.overrides.hangDiagnostic = [diagnostic]

        // -- Act --
        try integration.receiveLegacyDiagnosticPayloads([payload])

        // -- Assert --
        XCTAssertEqual(fixture.transportAdapter.sendEventWithTraceStateInvocations.count, 1)
        let capture = try XCTUnwrap(fixture.transportAdapter.sendEventWithTraceStateInvocations.first)
        XCTAssertNil(capture.event.threads)
        XCTAssertNil(capture.event.debugMeta)
        XCTAssertNil(capture.event.exceptions?.first?.stacktrace)
        XCTAssertEqual(capture.event.exceptions?.first?.mechanism?.type, "mx_hang_diagnostic")
        XCTAssertEqual(capture.attachments.count, 1)
        let attachment = try XCTUnwrap(capture.attachments.first)
        XCTAssertEqual(attachment.filename, "MXDiagnosticPayload.json")
        XCTAssertEqual(attachment.data, rawDiagnostic)
    }

    func testCaptureEvent_whenMetricKitDiagnosticFromPreviousProcess_shouldSendDiagnosticVersionsWithoutCurrentScopeData() throws {
        // -- Arrange --
        let sut = fixture.getSut(configureOptions: { options in
            options.releaseName = "io.sentry.app@2.0.0+20"
        })
        let scope = givenHubScopeWithCurrentRunData(client: sut)
        let manager = givenMetricKitManager(releaseName: sut.options.releaseName)
        let payload = try givenHangPayload(appVersion: "1.2.3", appBuild: "45", pid: 1_337, timeStampBegin: Self.metricKitProcessStartDate.addingTimeInterval(-3_600))

        // -- Act --
        manager.didReceive([payload])

        // -- Assert --
        let capture = try XCTUnwrap(fixture.transportAdapter.sendEventWithTraceStateInvocations.first)
        let event = capture.event
        XCTAssertEqual(event.isFromPreviousProcess, true)
        XCTAssertEqual(event.releaseName, "io.sentry.app@1.2.3+45")
        XCTAssertEqual(event.dist, "45")
        // Only the attributes known for the diagnostic are sent. The running kernel version,
        // jailbreak state, app name, build type and app start time are left out.
        let osContext = try XCTUnwrap(event.context?["os"])
        XCTAssertEqual(osContext["name"] as? String, "iOS")
        XCTAssertEqual(osContext["version"] as? String, "18.6.2")
        XCTAssertEqual(osContext["build"] as? String, "22G100")
        XCTAssertNil(osContext["kernel_version"])
        XCTAssertNil(osContext["rooted"])
        let appContext = try XCTUnwrap(event.context?["app"])
        XCTAssertEqual(appContext["app_identifier"] as? String, "io.sentry.app")
        XCTAssertEqual(appContext["app_version"] as? String, "1.2.3")
        XCTAssertEqual(appContext["app_build"] as? String, "45")
        XCTAssertNil(appContext["app_name"])
        XCTAssertNil(appContext["build_type"])
        XCTAssertNil(appContext["app_start_time"])
        // The client adds no state of the running process either.
        XCTAssertNil(appContext["app_memory"])
        XCTAssertNil(appContext["in_foreground"])
        XCTAssertNil(appContext["is_active"])
        XCTAssertNil(appContext["view_names"])
        let deviceContext = try XCTUnwrap(event.context?["device"])
        XCTAssertEqual(deviceContext["model"] as? String, "iPhone17,1")
        XCTAssertEqual(deviceContext["arch"] as? String, "arm64e")
        XCTAssertNil(deviceContext[SentryDeviceContextFreeMemoryKey])
        XCTAssertNil(deviceContext["processor_count"])
        XCTAssertNil(event.context?["culture"])
        XCTAssertNil(event.context?["trace"])
        XCTAssertNil(event.tags)
        XCTAssertNil(event.extra)
        XCTAssertNil(event.breadcrumbs)
        XCTAssertNil(event.user?.email)
        XCTAssertEqual(capture.attachments.count, 0)
        XCTAssertEqual(fixture.eventContextEnricher.enrichWithAppStateInvocations.count, 0)
        // The hub's scope stays as it was.
        XCTAssertEqual(scope.tags, ["tag": "value"])
        XCTAssertEqual(scope.breadcrumbs().count, 1)
    }

    func testCaptureEvent_whenMetricKitDiagnosticFromCurrentAppRun_shouldApplyScope() throws {
        // -- Arrange --
        let sut = fixture.getSut(configureOptions: { options in
            options.releaseName = "io.sentry.app@2.0.0+20"
        })
        givenHubScopeWithCurrentRunData(client: sut)
        let manager = givenMetricKitManager(releaseName: sut.options.releaseName)
        let payload = try givenHangPayload(appVersion: "2.0.0", appBuild: "20", pid: Self.metricKitProcessIdentifier, timeStampBegin: Self.metricKitProcessStartDate.addingTimeInterval(60))

        // -- Act --
        manager.didReceive([payload])

        // -- Assert --
        let capture = try XCTUnwrap(fixture.transportAdapter.sendEventWithTraceStateInvocations.first)
        let event = capture.event
        XCTAssertEqual(event.isFromPreviousProcess, false)
        XCTAssertEqual(event.releaseName, "io.sentry.app@2.0.0+20")
        XCTAssertEqual(event.tags, ["tag": "value"])
        XCTAssertEqual(event.breadcrumbs?.count, 1)
        XCTAssertEqual(event.user?.email, "user@sentry.io")
        let appContext = try XCTUnwrap(event.context?["app"])
        XCTAssertEqual(appContext["app_version"] as? String, "2.0.0")
        XCTAssertEqual(appContext["build_type"] as? String, "app store")
        let deviceContext = try XCTUnwrap(event.context?["device"])
        XCTAssertEqual(deviceContext["model"] as? String, "iPhone17,1")
        XCTAssertEqual(deviceContext[SentryDeviceContextFreeMemoryKey] as? Int, 123_456)
        XCTAssertEqual(capture.attachments, [TestData.dataAttachment])
    }

    private static let metricKitProcessIdentifier: pid_t = 4_242
    private static let metricKitProcessStartDate = Date(timeIntervalSince1970: 1_700_000_000)

    @discardableResult
    private func givenHubScopeWithCurrentRunData(client: SentryClientInternal) -> Scope {
        let scope = Scope()
        let hub = SentryHubInternal(client: client, andScope: scope, activeCrashReporterState: TestSentryCrashReporterState(), andDispatchQueue: TestSentryDispatchQueueWrapper())
        SentrySDK.setStart(with: client.options)
        SentrySDKInternal.setCurrentHub(hub)
        // Creating the hub enriches the scope with the contexts of the running app, so the
        // contexts of the current app version are set afterwards.
        scope.setContext(value: ["name": "iOS", "version": "26.0", "build": "23A341", "kernel_version": "Darwin 25.0.0", "rooted": false], key: "os")
        scope.setContext(value: ["app_identifier": "io.sentry.app", "app_name": "App", "app_version": "2.0.0", "app_build": "20", "build_type": "app store", "app_start_time": "2026-10-05T10:00:00.000Z"], key: "app")
        scope.setContext(value: ["model": "iPhone17,1", "arch": "arm64e", SentryDeviceContextFreeMemoryKey: 1_000], key: "device")
        scope.setTag(value: "value", key: "tag")
        scope.setUser(TestData.user)
        scope.addBreadcrumb(TestData.crumb)
        scope.addAttachment(TestData.dataAttachment)
        return scope
    }

    private func givenMetricKitManager(releaseName: String?) -> SentryMXManager {
        SentryMXManager(
            diagnosticCapturer: SentryMXDiagnosticCapturer(
                inAppLogic: SentryInAppLogic(inAppIncludes: []),
                attachDiagnosticAsAttachment: false,
                enabledDiagnostics: [.hang],
                releaseName: releaseName,
                bundleInfo: [
                    "CFBundleIdentifier": "io.sentry.app",
                    "CFBundleShortVersionString": "2.0.0",
                    "CFBundleVersion": "20"
                ],
                processIdentifier: Self.metricKitProcessIdentifier,
                processStartDate: Self.metricKitProcessStartDate,
                eventSourceSink: TestEventSources.hubSink()
            )
        )
    }

    private func givenHangPayload(appVersion: String, appBuild: String, pid: pid_t, timeStampBegin: Date) throws -> TestMXDiagnosticPayload {
        let metaData = TestMXMetaData()
        metaData.overrides.applicationBuildVersion = appBuild
        metaData.overrides.osVersion = "iPhone OS 18.6.2 (22G100)"
        metaData.overrides.pid = pid
        let diagnostic = TestMXHangDiagnostic()
        diagnostic.overrides.callStackTree.overrides.jsonRepresentation = try contentsOfResource("MetricKitCallstacks/not-per-thread-only-one-frame")
        diagnostic.overrides.metaData = metaData
        diagnostic.overrides.applicationVersion = appVersion
        let payload = TestMXDiagnosticPayload()
        payload.overrides.hangDiagnostic = [diagnostic]
        payload.overrides.timeStampBegin = timeStampBegin
        return payload
    }

    func testCaptureEvent_whenMetricKitHasNoStacktrace_shouldNotAttachCurrentThreads() throws {
        // -- Arrange --
        let sut = fixture.getSut(configureOptions: { options in
            options.attachStacktrace = true
            options.attachAllThreads = true
        })

        for mechanism in ["MXCrashDiagnostic", "mx_disk_write_exception", "mx_cpu_exception", "mx_hang_diagnostic", "mx_app_launch_diagnostic", "mx_memory_exception"] {
            let event = Event(level: .warning)
            let exception = Exception(value: "Diagnostic without a decoded call stack", type: "MetricKit")
            exception.mechanism = Mechanism(type: mechanism)
            event.exceptions = [exception]

            // -- Act --
            sut.capture(event: event)

            // -- Assert --
            let actual = try lastSentEvent()
            XCTAssertNil(actual.threads, mechanism)
            XCTAssertNil(actual.debugMeta, mechanism)
            XCTAssertNil(actual.exceptions?.first?.stacktrace, mechanism)
            XCTAssertEqual(actual.exceptions?.first?.mechanism?.type, mechanism)
        }
    }

    func testCaptureEvent_whenMetricKitHasStacktrace_shouldPreserveDiagnosticData() throws {
        // -- Arrange --
        let sut = fixture.getSut()
        let event = givenEventWithThreads()
        event.debugMeta = [TestData.debugImage]
        let exception = Exception(value: "Hang diagnostic", type: "MXHangDiagnostic")
        exception.mechanism = Mechanism(type: "mx_hang_diagnostic")
        exception.stacktrace = event.threads?.first?.stacktrace
        event.exceptions = [exception]
        let threads = event.threads
        let debugMeta = event.debugMeta
        let stacktrace = exception.stacktrace

        // -- Act --
        sut.capture(event: event)

        // -- Assert --
        let actual = try lastSentEvent()
        XCTAssertEqual(actual.threads, threads)
        XCTAssertEqual(actual.debugMeta, debugMeta)
        XCTAssertEqual(actual.exceptions?.first?.stacktrace, stacktrace)
    }
#endif

    func testCaptureEvent_whenEventIsFromPreviousProcess_shouldNotApplyScopeOrCurrentState() throws {
        // -- Arrange --
        let sut = fixture.getSut(configureOptions: { options in
            options.attachStacktrace = true
        })
        let scope = fixture.scope
        scope.setUser(fixture.user)
        scope.addBreadcrumb(TestData.crumb)
        scope.setExtra(value: "extra", key: "key")
        scope.setLevel(.fatal)
        scope.span = SentryTracer(transactionContext: TransactionContext(name: "", operation: ""), hub: nil)
        let event = Event(level: .warning)
        event.message = fixture.message
        event.context = ["app": ["app_version": "1.0.0"], "device": ["model": "iPhone17,1"]]
        event.isFromPreviousProcess = true

        // -- Act --
        sut.capture(event: event, scope: scope)

        // -- Assert --
        let capture = try XCTUnwrap(fixture.transportAdapter.sendEventWithTraceStateInvocations.last)
        let actual = capture.event
        XCTAssertNil(actual.tags)
        XCTAssertNil(actual.extra)
        XCTAssertNil(actual.breadcrumbs)
        XCTAssertNil(actual.user?.email)
        XCTAssertEqual(actual.level, .warning)
        XCTAssertEqual(actual.environment, sut.options.environment)
        XCTAssertNil(actual.threads)
        XCTAssertNil(actual.debugMeta)
        XCTAssertNil(actual.context?["trace"])
        XCTAssertNil(actual.context?["culture"])
        XCTAssertEqual(actual.context?["app"] as? [String: String], ["app_version": "1.0.0"])
        XCTAssertEqual(actual.context?["device"] as? [String: String], ["model": "iPhone17,1"])
        XCTAssertEqual(fixture.eventContextEnricher.enrichWithAppStateInvocations.count, 0)
        XCTAssertEqual(capture.attachments.count, 0)
    }

    func testCaptureEvent_whenEventIsFromPreviousProcess_shouldNotOverlayCurrentScope() throws {
        // -- Arrange --
        let sut = fixture.getSut()
        let currentScope = Scope()
        currentScope.setTag(value: "current", key: "layer")
        let event = Event()
        event.isFromPreviousProcess = true

        // -- Act --
        SentryDependencyContainer.sharedInstance().currentScopeStorage.withScope(currentScope) {
            sut.capture(event: event, scope: Scope())
        }

        // -- Assert --
        XCTAssertNil(try lastSentEvent().tags)
    }

    func testCaptureEvent_whenEventIsFromPreviousProcessWithHintAttachment_shouldSendOnlyHintAttachment() throws {
        // -- Arrange --
        let sut = fixture.getSut()
        let event = Event()
        event.isFromPreviousProcess = true
        let hint = Hint()
        let attachment = Attachment(data: Data("diagnostic".utf8), filename: "MXDiagnosticPayload.json")
        hint.attachments = [attachment]

        // -- Act --
        sut.capture(event: event, scope: fixture.scope, hint: hint)

        // -- Assert --
        let capture = try XCTUnwrap(fixture.transportAdapter.sendEventWithTraceStateInvocations.last)
        XCTAssertEqual(capture.attachments, [attachment])
    }

    func testCaptureEventWithAttachStacktrace() throws {
        let event = Event(level: SentryLevel.fatal)
        event.message = fixture.message
        let eventId = fixture.getSut(configureOptions: { options in
            options.attachStacktrace = true
        }).capture(event: event)

        eventId.assertIsNotEmpty()
        let actual = try lastSentEvent()
        XCTAssertEqual(event.level, actual.level)
        XCTAssertEqual(event.message, actual.message)
        assertValidDebugMeta(actual: actual.debugMeta, forThreads: event.threads)
        assertValidThreads(actual: event.threads)
    }

    func testCaptureErrorWithoutAttachStacktrace() throws {
        let eventId = fixture.getSut(configureOptions: { options in
            options.attachStacktrace = false
        }).capture(error: error, scope: fixture.scope)

        eventId.assertIsNotEmpty()
        let actual = try lastSentEventWithAttachment()
        try assertValidErrorEvent(actual, error)
    }

    func testCaptureEvent_whenAttachAllThreadsEnabled_shouldUseGetCurrentThreadsWithStackTrace() throws {
        let event = Event(level: SentryLevel.fatal)
        event.message = fixture.message

        fixture.getSut(configureOptions: { options in
            options.attachStacktrace = true
            options.attachAllThreads = true
        }).capture(event: event)

        let actual = try lastSentEvent()
        XCTAssertEqual(1, fixture.threadInspector.getCurrentThreadsWithStackTraceInvocations)
        XCTAssertEqual(0, fixture.threadInspector.getCurrentThreadsInvocations)
        // We assert getCurrentThreadsInvocations calls before `assertValidThreads` because it is called during the assert
        assertValidThreads(actual: actual.threads)
        assertValidDebugMeta(actual: actual.debugMeta, forThreads: actual.threads)
    }

    func testCaptureEvent_whenAttachAllThreadsDisabled_shouldUseGetCurrentThreads() throws {
        let event = Event(level: SentryLevel.fatal)
        event.message = fixture.message

        fixture.getSut(configureOptions: { options in
            options.attachStacktrace = true
            options.attachAllThreads = false
        }).capture(event: event)

        let actual = try lastSentEvent()
        XCTAssertEqual(0, fixture.threadInspector.getCurrentThreadsWithStackTraceInvocations)
        XCTAssertEqual(1, fixture.threadInspector.getCurrentThreadsInvocations)

        // We assert getCurrentThreadsInvocations calls before `assertValidThreads` because it is called during the assert
        assertValidThreads(actual: actual.threads)
    }

    func testCaptureEvent_whenAttachAllThreadsEnabled_andAttachStacktraceDisabled_shouldNotAttachThreads() throws {
        let event = Event(level: SentryLevel.info)
        event.message = fixture.message

        fixture.getSut(configureOptions: { options in
            options.attachStacktrace = false
            options.attachAllThreads = true
        }).capture(event: event)

        let actual = try lastSentEvent()
        XCTAssertNil(actual.threads)
        XCTAssertEqual(0, fixture.threadInspector.getCurrentThreadsWithStackTraceInvocations)
        XCTAssertEqual(0, fixture.threadInspector.getCurrentThreadsInvocations)
    }

    func testCaptureEvent_whenAttachAllThreadsEnabled_andThreadsAlreadyAttached_shouldKeepExistingThreads() throws {
        let sut = fixture.getSut(configureOptions: { options in
            options.attachStacktrace = true
            options.attachAllThreads = true
        })

        let event = givenEventWithThreads()
        sut.capture(event: event)

        let actual = try lastSentEvent()
        XCTAssertEqual(event.threads, actual.threads)
        XCTAssertEqual(0, fixture.threadInspector.getCurrentThreadsWithStackTraceInvocations)
        XCTAssertEqual(0, fixture.threadInspector.getCurrentThreadsInvocations)
    }

    func testCaptureEvent_whenAttachAllThreadsOverrideEnabled_andGlobalDisabled_shouldUseGetCurrentThreadsWithStackTrace() throws {
        let event = Event(level: SentryLevel.fatal)
        event.message = fixture.message
        event.attachAllThreadsOverride = NSNumber(value: true)

        fixture.getSut(configureOptions: { options in
            options.attachStacktrace = true
            options.attachAllThreads = false
        }).capture(event: event)

        let actual = try lastSentEvent()
        XCTAssertEqual(1, fixture.threadInspector.getCurrentThreadsWithStackTraceInvocations)
        XCTAssertEqual(0, fixture.threadInspector.getCurrentThreadsInvocations)
        assertValidThreads(actual: actual.threads)
        assertValidDebugMeta(actual: actual.debugMeta, forThreads: actual.threads)
    }

    func testCaptureEvent_whenAttachAllThreadsOverrideDisabled_andGlobalEnabled_shouldUseGetCurrentThreads() throws {
        let event = Event(level: SentryLevel.fatal)
        event.message = fixture.message
        event.attachAllThreadsOverride = NSNumber(value: false)

        fixture.getSut(configureOptions: { options in
            options.attachStacktrace = true
            options.attachAllThreads = true
        }).capture(event: event)

        let actual = try lastSentEvent()
        XCTAssertEqual(0, fixture.threadInspector.getCurrentThreadsWithStackTraceInvocations)
        XCTAssertEqual(1, fixture.threadInspector.getCurrentThreadsInvocations)
        assertValidThreads(actual: actual.threads)
    }

    func testCaptureMessage_whenAttachAllThreadsOverrideEnabled_shouldUseGetCurrentThreadsWithStackTrace() throws {
        fixture.getSut(configureOptions: { options in
            options.attachStacktrace = true
            options.attachAllThreads = false
        }).capture(message: fixture.messageAsString, scope: fixture.scope, attachAllThreads: NSNumber(value: true))

        let actual = try lastSentEvent()
        XCTAssertEqual(1, fixture.threadInspector.getCurrentThreadsWithStackTraceInvocations)
        XCTAssertEqual(0, fixture.threadInspector.getCurrentThreadsInvocations)
        assertValidThreads(actual: actual.threads)
    }

    func testCaptureError_whenAttachAllThreadsOverrideEnabled_shouldUseGetCurrentThreadsWithStackTrace() throws {
        fixture.getSut(configureOptions: { options in
            options.attachStacktrace = true
            options.attachAllThreads = false
        }).capture(error: error, scope: fixture.scope, attachAllThreads: NSNumber(value: true))

        let actual = try lastSentEventWithAttachment()
        XCTAssertEqual(1, fixture.threadInspector.getCurrentThreadsWithStackTraceInvocations)
        XCTAssertEqual(0, fixture.threadInspector.getCurrentThreadsInvocations)
        assertValidThreads(actual: actual.threads)
    }

    func testCaptureException_whenAttachAllThreadsOverrideEnabled_shouldUseGetCurrentThreadsWithStackTrace() throws {
        fixture.getSut(configureOptions: { options in
            options.attachStacktrace = true
            options.attachAllThreads = false
        }).capture(exception: exception, scope: fixture.scope, attachAllThreads: NSNumber(value: true))

        let actual = try lastSentEventWithAttachment()
        XCTAssertEqual(1, fixture.threadInspector.getCurrentThreadsWithStackTraceInvocations)
        XCTAssertEqual(0, fixture.threadInspector.getCurrentThreadsInvocations)
        assertValidThreads(actual: actual.threads)
    }

    func testCaptureEvent_RetrievesDebugMetaFromCache() throws {
        let event = Event(level: SentryLevel.warning)

        let eventId = fixture.getSut().capture(event: event)

        eventId.assertIsNotEmpty()

        let actual = try lastSentEvent()
        XCTAssertNotNil(actual.debugMeta)
        XCTAssertEqual(1, fixture.debugImageProvider.getDebugImagesFromCacheForThreadsInvocations.count, "Client must retrieve debug images from cache.")
    }

    func testCaptureErrorWithEnum() throws {
        let eventId = fixture.getSut().capture(error: TestError.invalidTest)

        eventId.assertIsNotEmpty()
        let error = TestError.invalidTest as NSError
        let actual = try lastSentEvent()
        try assertValidErrorEvent(actual, error, exceptionValue: "invalidTest (Code: 0)")
    }

    func testCaptureErrorUsesErrorDebugDescriptionWhenSet() throws {
        let error = NSError(
            domain: "com.sentry",
            code: 999,
            userInfo: [NSDebugDescriptionErrorKey: "Custom error description"]
        )
        let eventId = fixture.getSut().capture(error: error)

        eventId.assertIsNotEmpty()
        let actual = try lastSentEvent()
        let exceptions = try XCTUnwrap(actual.exceptions)
        XCTAssertEqual("Custom error description (Code: 999)", try XCTUnwrap(exceptions.first).value)
    }

    func testCaptureErrorUsesErrorCodeAsDescriptionIfNoCustomDescriptionProvided() throws {
        let error = NSError(
            domain: "com.sentry",
            code: 999,
            userInfo: [:]
        )
        let eventId = fixture.getSut().capture(error: error)

        eventId.assertIsNotEmpty()
        let actual = try lastSentEvent()
        do {
            let exceptions = try XCTUnwrap(actual.exceptions)
            XCTAssertEqual("Code: 999", try XCTUnwrap(exceptions.first).value)
        } catch {
            XCTFail("Exception expected but was nil")
        }
    }

    func testCaptureSwiftError_UsesSwiftStringDescription() throws {
        let eventId = fixture.getSut().capture(error: SentryClientError.someError)

        eventId.assertIsNotEmpty()
        let actual = try lastSentEvent()
        do {
            let exceptions = try XCTUnwrap(actual.exceptions)
            XCTAssertEqual("someError (Code: 1)", try XCTUnwrap(exceptions.first).value)
        } catch {
            XCTFail("Exception expected but was nil")
        }
    }

    func testCaptureSwiftErrorStruct_UsesSwiftStringDescription() throws {
        let eventId = fixture.getSut().capture(error: XMLParsingError(line: 10, column: 12, kind: .internalError))

        eventId.assertIsNotEmpty()
        let actual = try lastSentEvent()
        do {
            let exceptions = try XCTUnwrap(actual.exceptions)
            XCTAssertEqual("XMLParsingError(line: 10, column: 12, kind: \(SentryTestSetup.testPrefix).XMLParsingError.ErrorKind.internalError) (Code: 1)", try XCTUnwrap(exceptions.first).value)
        } catch {
            XCTFail("Exception expected but was nil")
        }
    }

    func testCaptureSwiftErrorWithData_UsesSwiftStringDescription() throws {
        let eventId = fixture.getSut().capture(error: SentryClientError.invalidInput("hello"))

        eventId.assertIsNotEmpty()
        let actual = try lastSentEvent()
        do {
            let exceptions = try XCTUnwrap(actual.exceptions)
            XCTAssertEqual("invalidInput(\"hello\") (Code: 0)", try XCTUnwrap(exceptions.first).value)
        } catch {
            XCTFail("Exception expected but was nil")
        }
    }

    func testCaptureSwiftErrorWithDebugDescription_UsesDebugDescription() throws {
        let eventId = fixture.getSut().capture(error: SentryClientErrorWithDebugDescription.someError)

        eventId.assertIsNotEmpty()
        let actual = try lastSentEvent()
        do {
            let exceptions = try XCTUnwrap(actual.exceptions)
            XCTAssertEqual("anotherError (Code: 0)", try XCTUnwrap(exceptions.first).value)
        } catch {
            XCTFail("Exception expected but was nil")
        }
    }

    func testCaptureErrorWithComplexUserInfo() throws {
        let url = try XCTUnwrap(URL(string: "https://github.com/getsentry"))
        let error = NSError(domain: "domain", code: 0, userInfo: ["url": url])
        let eventId = fixture.getSut().capture(error: error, scope: fixture.scope)

        eventId.assertIsNotEmpty()

        let actual = try lastSentEventWithAttachment()
        let context = try XCTUnwrap(actual.context)
        let userInfo = try XCTUnwrap(context["user info"])
        XCTAssertEqual(url.absoluteString, userInfo["url"] as? String)
    }

    func testCaptureErrorWithNestedUnderlyingErrors() throws {
        let error = NSError(domain: "domain1", code: 100, userInfo: [
            NSUnderlyingErrorKey: NSError(domain: "domain2", code: 101, userInfo: [
                NSUnderlyingErrorKey: NSError(domain: "domain3", code: 102)
            ])
        ])

        fixture.getSut().capture(error: error)

        let lastSentEventArguments = try XCTUnwrap(fixture.transportAdapter.sendEventWithTraceStateInvocations.last)
        XCTAssertEqual(try XCTUnwrap(lastSentEventArguments.event.exceptions).count, 3)
        XCTAssertEqual(try XCTUnwrap(lastSentEventArguments.event.exceptions?.first?.mechanism?.meta?.error).code, 102)
        XCTAssertEqual(try XCTUnwrap(lastSentEventArguments.event.exceptions?.last?.mechanism?.meta?.error).code, 100)
    }

    func testCaptureErrorWithInvalidUnderlyingError() throws {
        let error = NSError(domain: "domain", code: 100, userInfo: [
            NSUnderlyingErrorKey: "garbage"
        ])

        fixture.getSut().capture(error: error)

        let lastSentEventArguments = try XCTUnwrap(fixture.transportAdapter.sendEventWithTraceStateInvocations.last)
        XCTAssertEqual(try XCTUnwrap(lastSentEventArguments.event.exceptions).count, 1)
        XCTAssertEqual(try XCTUnwrap(lastSentEventArguments.event.exceptions?.first?.mechanism?.meta?.error).code, 100)
        XCTAssertEqual(try XCTUnwrap(lastSentEventArguments.event.exceptions?.last?.mechanism?.meta?.error).code, 100)
    }

    func testCaptureErrorWithNestedInvalidUnderlyingError() throws {
        let error = NSError(domain: "domain1", code: 100, userInfo: [
            NSUnderlyingErrorKey: NSError(domain: "domain2", code: 101, userInfo: [
                NSUnderlyingErrorKey: "More garbage"
            ])
        ])

        fixture.getSut().capture(error: error)

        let lastSentEventArguments = try XCTUnwrap(fixture.transportAdapter.sendEventWithTraceStateInvocations.last)
        XCTAssertEqual(try XCTUnwrap(lastSentEventArguments.event.exceptions).count, 2)
        XCTAssertEqual(try XCTUnwrap(lastSentEventArguments.event.exceptions?.first?.mechanism?.meta?.error).code, 101)
        XCTAssertEqual(try XCTUnwrap(lastSentEventArguments.event.exceptions?.last?.mechanism?.meta?.error).code, 100)
    }

    func testSessionDelegate_whenHandlerReturnsSession_shouldBridgeIdenticalObject() {
        // -- Arrange --
        let session = fixture.session
        let delegate = SentryTestSessionDelegate { session }

        // -- Act --
        let result = Dynamic(delegate).incrementSessionErrors().asObject

        // -- Assert --
        XCTAssertIdentical(result, session)
    }

    func testSessionDelegate_whenHandlerReturnsNil_shouldBridgeNil() {
        // -- Arrange --
        let delegate = SentryTestSessionDelegate { nil }

        // -- Act --
        let result = Dynamic(delegate).incrementSessionErrors().asObject

        // -- Assert --
        XCTAssertNil(result)
    }

    func testCaptureErrorWithSession() throws {
        let sessionBlockExpectation = expectation(description: "session block gets called")
        let scope = Scope()
        let sut = fixture.getSut()
        let sessionDelegate = SentryTestSessionDelegate {
            sessionBlockExpectation.fulfill()
            return self.fixture.session
        }
        sut.sessionDelegate = sessionDelegate
        let eventId = sut.capture(error: error, scope: scope)
        wait(for: [sessionBlockExpectation], timeout: 0.2)

        eventId.assertIsNotEmpty()
        XCTAssertNotNil(fixture.transportAdapter.sentEventsWithSessionTraceState.last)
        if let eventWithSessionArguments = fixture.transportAdapter.sentEventsWithSessionTraceState.last {
            try assertValidErrorEvent(eventWithSessionArguments.event, error)
            XCTAssertEqual(fixture.session, eventWithSessionArguments.session)

            let expectedTraceContext = TraceContext(trace: scope.propagationContext.traceId, options: Options(), replayId: nil)
            XCTAssertEqual(eventWithSessionArguments.traceContext?.traceId,
                           expectedTraceContext.traceId)
        }
    }

    func testCaptureErrorWithOutSession() throws {
        let sessionBlockExpectation = expectation(description: "session block gets called")
        let scope = Scope()
        let sut = fixture.getSut()
        let sessionDelegate = SentryTestSessionDelegate {
            sessionBlockExpectation.fulfill()
            return nil
        }
        sut.sessionDelegate = sessionDelegate
        let eventId = sut.capture(error: error, scope: scope)
        wait(for: [sessionBlockExpectation], timeout: 0.2)

        eventId.assertIsNotEmpty()
        let eventWithSessionArguments = try XCTUnwrap(fixture.transportAdapter.sendEventWithTraceStateInvocations.last)

        try assertValidErrorEvent(eventWithSessionArguments.event, error)

        let expectedTraceContext = TraceContext(trace: scope.propagationContext.traceId, options: Options(), replayId: nil)
        XCTAssertEqual(eventWithSessionArguments.traceContext?.traceId,
                       expectedTraceContext.traceId)
    }

    func testCaptureErrorWithSession_WithBeforeSendReturnsNil() throws {
        let sessionBlockExpectation = expectation(description: "session block does not get called")
        sessionBlockExpectation.isInverted = true

        let sut = fixture.getSut(configureOptions: { options in
            options.beforeSend = { _ in return nil }
        })
        let sessionDelegate = SentryTestSessionDelegate {
            // This should NOT be called
            sessionBlockExpectation.fulfill()
            return self.fixture.session
        }
        sut.sessionDelegate = sessionDelegate
        let eventId = sut.capture(error: error, scope: Scope())
        wait(for: [sessionBlockExpectation], timeout: 0.2)

        eventId.assertIsEmpty()
    }

    func testCaptureEvent_whenLevelIsError_shouldIncrementSessionErrors() throws {
        // -- Arrange --
        let sut = fixture.getSut()
        var incrementCount = 0
        let sessionDelegate = SentryTestSessionDelegate {
            incrementCount += 1
            return self.fixture.session
        }
        sut.sessionDelegate = sessionDelegate
        let event = Event(level: .error)
        event.message = fixture.message

        // -- Act --
        let eventId = sut.capture(event: event, scope: Scope())

        // -- Assert --
        eventId.assertIsNotEmpty()
        XCTAssertEqual(incrementCount, 1)
        let args = try XCTUnwrap(fixture.transportAdapter.sentEventsWithSessionTraceState.last)
        XCTAssertEqual(args.event.eventId, event.eventId)
        XCTAssertEqual(args.session, fixture.session)
        XCTAssertEqual(fixture.transportAdapter.sendEventWithTraceStateInvocations.count, 0)
    }

    func testCaptureEventWithHint_whenLevelIsFatal_shouldIncrementSessionErrors() throws {
        // -- Arrange --
        let sut = fixture.getSut()
        var incrementCount = 0
        let sessionDelegate = SentryTestSessionDelegate {
            incrementCount += 1
            return self.fixture.session
        }
        sut.sessionDelegate = sessionDelegate
        let event = Event(level: .fatal)
        event.message = fixture.message

        // -- Act --
        let eventId = sut.capture(event: event, scope: Scope(), hint: Hint())

        // -- Assert --
        eventId.assertIsNotEmpty()
        XCTAssertEqual(incrementCount, 1)
        let args = try XCTUnwrap(fixture.transportAdapter.sentEventsWithSessionTraceState.last)
        XCTAssertEqual(args.event.eventId, event.eventId)
    }

    func testCaptureEvent_whenNoLevelAndHasException_shouldIncrementSessionErrors() throws {
        // -- Arrange --
        let sut = fixture.getSut()
        var incrementCount = 0
        let sessionDelegate = SentryTestSessionDelegate {
            incrementCount += 1
            return self.fixture.session
        }
        sut.sessionDelegate = sessionDelegate
        let event = Event()
        event.exceptions = [Exception(value: "value", type: "type")]

        // -- Act --
        sut.capture(event: event, scope: Scope())

        // -- Assert --
        XCTAssertEqual(incrementCount, 1)
        XCTAssertEqual(fixture.transportAdapter.sentEventsWithSessionTraceState.count, 1)
    }

    func testCaptureEvent_whenLevelIsWarning_shouldNotIncrementSessionErrors() throws {
        // -- Arrange --
        let sut = fixture.getSut()
        var incrementCount = 0
        let sessionDelegate = SentryTestSessionDelegate {
            incrementCount += 1
            return self.fixture.session
        }
        sut.sessionDelegate = sessionDelegate
        let event = Event(level: .warning)
        event.exceptions = [Exception(value: "value", type: "type")]

        // -- Act --
        sut.capture(event: event, scope: Scope())

        // -- Assert --
        XCTAssertEqual(incrementCount, 0)
        XCTAssertEqual(fixture.transportAdapter.sentEventsWithSessionTraceState.count, 0)
        XCTAssertEqual(fixture.transportAdapter.sendEventWithTraceStateInvocations.count, 1)
    }

    func testCaptureEvent_whenEventIsFromPreviousProcess_shouldNotIncrementSessionErrors() throws {
        // -- Arrange --
        let sut = fixture.getSut()
        var incrementCount = 0
        let sessionDelegate = SentryTestSessionDelegate {
            incrementCount += 1
            return self.fixture.session
        }
        sut.sessionDelegate = sessionDelegate
        let event = Event(level: .error)
        event.isFromPreviousProcess = true

        // -- Act --
        sut.capture(event: event, scope: Scope())

        // -- Assert --
        XCTAssertEqual(incrementCount, 0)
        XCTAssertEqual(fixture.transportAdapter.sendEventWithTraceStateInvocations.count, 1)
    }

#if !SDK_V10
    func testCaptureEvent_whenEventIsAppHang_shouldNotIncrementSessionErrors() throws {
        // -- Arrange --
        let sut = fixture.getSut()
        var incrementCount = 0
        let sessionDelegate = SentryTestSessionDelegate {
            incrementCount += 1
            return self.fixture.session
        }
        sut.sessionDelegate = sessionDelegate
        let event = Event(level: .error)
        event.exceptions = [Exception(value: "App hanging", type: SentryAppHangTypeMapper.getExceptionType(anrType: .fullyBlocking))]

        // -- Act --
        sut.capture(event: event, scope: Scope())

        // -- Assert --
        XCTAssertEqual(incrementCount, 0)
        XCTAssertEqual(fixture.transportAdapter.sendEventWithTraceStateInvocations.count, 1)
    }
#endif // !SDK_V10

    func testCaptureEvent_whenBeforeSendReturnsNil_shouldNotIncrementSessionErrors() {
        // -- Arrange --
        let sut = fixture.getSut(configureOptions: { options in
            options.beforeSend = { _ in return nil }
        })
        var incrementCount = 0
        let sessionDelegate = SentryTestSessionDelegate {
            incrementCount += 1
            return self.fixture.session
        }
        sut.sessionDelegate = sessionDelegate

        // -- Act --
        let eventId = sut.capture(event: Event(level: .error), scope: Scope())

        // -- Assert --
        eventId.assertIsEmpty()
        XCTAssertEqual(incrementCount, 0)
    }

    func testCaptureEvent_whenErrorEventHasAdditionalEnvelopeItems_shouldKeepItems() throws {
        // -- Arrange --
        let sut = fixture.getSut()
        var incrementCount = 0
        let sessionDelegate = SentryTestSessionDelegate {
            incrementCount += 1
            return self.fixture.session
        }
        sut.sessionDelegate = sessionDelegate
        let data = Data("{}".utf8)
        let item = SentryEnvelopeItem(header: SentryEnvelopeItemHeader(type: "attachment", length: UInt(data.count)), data: data)

        // -- Act --
        sut.capture(event: Event(level: .error), scope: Scope(), additionalEnvelopeItems: [item])

        // -- Assert --
        XCTAssertEqual(incrementCount, 0)
        XCTAssertEqual(fixture.transportAdapter.sendEventWithTraceStateInvocations.first?.additionalEnvelopeItems.first, item)
    }

    func testCaptureFatalEventWithSession() throws {
        let scope = fixture.scope
        scope.setLevel(SentryLevel.info)
        let user = fixture.user
        scope.setUser(user)

        let eventId = fixture.getSut().captureFatalEvent(fixture.event, with: fixture.session, with: scope)

        eventId.assertIsNotEmpty()

        XCTAssertNotNil(fixture.transportAdapter.sentEventsWithSessionTraceState.last)
        let args = try XCTUnwrap(fixture.transportAdapter.sentEventsWithSessionTraceState.last)
        let event = args.event
        XCTAssertEqual(event.eventId, fixture.event.eventId)
        XCTAssertEqual(event.message, fixture.event.message)
        XCTAssertNil(event.tags, "Tags from scope must not be applied to crash events.")
        XCTAssertEqual(args.session, fixture.session)
    }

    func testCaptureCrashWithSession_DoesntOverideStacktrace() throws {
        let event = TestData.event
        event.threads = nil
        event.debugMeta = nil

        fixture.getSut().captureFatalEvent(event, with: fixture.session, with: fixture.scope)

        XCTAssertNotNil(fixture.transportAdapter.sentEventsWithSessionTraceState.last)
        let args = try XCTUnwrap(fixture.transportAdapter.sentEventsWithSessionTraceState.last)
        XCTAssertNil(args.event.threads)
        XCTAssertNil(args.event.debugMeta)
    }

    func testCaptureFatalEvent() throws {
        let eventId = fixture.getSut().captureFatalEvent(fixture.event, with: fixture.scope)

        eventId.assertIsNotEmpty()

        let event = try lastSentEvent()
        XCTAssertEqual(fixture.event.eventId, event.eventId)
        XCTAssertEqual(fixture.event.message, event.message)
        XCTAssertNil(event.tags, "Tags from scope must not be applied to crash events.")
    }

    func testCaptureFatalEvent_whenScopeHasAttachments_shouldNotSendScopeAttachments() throws {
        // -- Arrange --
        let scope = fixture.scope

        // -- Act --
        let eventId = fixture.getSut().captureFatalEvent(fixture.event, with: scope)

        // -- Assert --
        eventId.assertIsNotEmpty()
        let arguments = try XCTUnwrap(fixture.transportAdapter.sendEventWithTraceStateInvocations.last)
        XCTAssertEqual(arguments.attachments, [], "Scope attachments belong to the current app run and must not be applied to fatal events from a previous run.")
    }

    func testCaptureFatalEventWithSession_whenScopeHasAttachments_shouldNotSendScopeAttachments() throws {
        // -- Arrange --
        let scope = fixture.scope

        // -- Act --
        let eventId = fixture.getSut().captureFatalEvent(fixture.event, with: fixture.session, with: scope)

        // -- Assert --
        eventId.assertIsNotEmpty()
        let arguments = try XCTUnwrap(fixture.transportAdapter.sentEventsWithSessionTraceState.last)
        XCTAssertEqual(arguments.attachments, [], "Scope attachments belong to the current app run and must not be applied to fatal events from a previous run.")
    }

    func testCaptureFatalEvent_whenScopeHasCrashReportAttachment_shouldSendOnlyCrashReportAttachment() throws {
        // -- Arrange --
        let scope = fixture.scope
        let tempFile = FileManager.default.temporaryDirectory.appendingPathComponent("crash-screenshot.png")
        try Data("data".utf8).write(to: tempFile)
        scope.addCrashReportAttachment(inPath: tempFile.path)

        // -- Act --
        let eventId = fixture.getSut().captureFatalEvent(fixture.event, with: scope)

        // -- Assert --
        eventId.assertIsNotEmpty()
        let arguments = try XCTUnwrap(fixture.transportAdapter.sendEventWithTraceStateInvocations.last)
        XCTAssertEqual(arguments.attachments.count, 1)
        XCTAssertEqual(arguments.attachments.first?.filename, "crash-screenshot.png")
        XCTAssertEqual(arguments.attachments.first?.path, tempFile.path)
    }

    @available(*, deprecated, message: "Testing deprecated beforeSendWithHint API")
    func testCaptureFatalEvent_whenBeforeSendWithHintAddsAttachment_shouldSendHintAttachment() throws {
        // -- Arrange --
        let scope = fixture.scope
        let hintAttachment = Attachment(data: Data("hint".utf8), filename: "hint.txt")
        let sut = fixture.getSut(configureOptions: { options in
            options.beforeSendWithHint = { event, hint in
                hint.attachments.append(hintAttachment)
                return event
            }
        })

        // -- Act --
        let eventId = sut.captureFatalEvent(fixture.event, with: scope)

        // -- Assert --
        eventId.assertIsNotEmpty()
        let arguments = try XCTUnwrap(fixture.transportAdapter.sendEventWithTraceStateInvocations.last)
        XCTAssertEqual(arguments.attachments, [hintAttachment])
    }

#if os(iOS) || os(tvOS) || os(visionOS)
    func testCaptureOOMEvent_RemovesMutableInfoFromDeviceContext() throws {
        // Arrange
        let oomEvent = TestData.oomEvent
        oomEvent.context = ["device":
                                [
                                    "free_memory": 1_000,
                                    "orientation": "landscape",
                                    "charging": true,
                                    "battery_level": 60,
                                    "thermal_state": "nominal",
                                    "hinge_status": "closed",
                                    "something": "else"
                                ],
                            "app": [
                                "app_memory": 1_000,
                                "something": "else"
                            ]
        ]

        // Act
        _ = fixture.getSut().captureFatalEvent(oomEvent, with: fixture.scope)

        // Assert
        let event = try lastSentEvent()
        XCTAssertEqual(oomEvent.eventId, event.eventId)

        let deviceContext = try XCTUnwrap(event.context?["device"] as? [String: Any])
        XCTAssertEqual(deviceContext.count, 1)
        XCTAssertEqual(deviceContext["something"] as? String, "else")

        let appContext = try XCTUnwrap(event.context?["app"] as? [String: Any])
        XCTAssertEqual(appContext.count, 1)
        XCTAssertEqual(appContext["something"] as? String, "else")
    }

    func testCaptureOOMEvent_WithNoContext_ContextNotModified() throws {
        let oomEvent = TestData.oomEvent

        _ = fixture.getSut().captureFatalEvent(oomEvent, with: Scope())

        let actual = try lastSentEvent()
        XCTAssertEqual(oomEvent.eventId, actual.eventId)
        XCTAssertEqual(oomEvent.context?.count, actual.context?.count)
    }

    func testCaptureOOMEvent_WithNoDeviceContext_ContextNotModified() throws {
        let oomEvent = TestData.oomEvent
        let scope = Scope()
        scope.setContext(value: ["some": "thing"], key: "any")

        _ = fixture.getSut().captureFatalEvent(oomEvent, with: scope)

        let actual = try lastSentEvent()
        XCTAssertEqual(oomEvent.eventId, actual.eventId)
        XCTAssertEqual(oomEvent.context?.count, actual.context?.count)
    }
#endif

    func testCaptureFatalEventWithSession_DoesntApplyCurrentScope() throws {
        // Arrange
        let scope = fixture.scope
        scope.setLevel(SentryLevel.info)
        let user = fixture.user
        user.email = "not@me.com"
        scope.setUser(user)

        // Act
        let eventId = fixture.getSut().captureFatalEvent(fixture.eventWithCrash, with: fixture.session, with: scope)

        // Assert
        eventId.assertIsNotEmpty()
        let event = try XCTUnwrap(fixture.transportAdapter.sentEventsWithSessionTraceState.last?.event)

        let expectedUser = try XCTUnwrap(TestData.user)
        let expectedContext = TestData.context
        XCTAssertEqual(event.user, expectedUser)
        XCTAssertEqual(event.level, .fatal)
        XCTAssertEqual(event.context?.count, expectedContext.count)
    }

    func testCaptureFatalEventWithSession_ScopeWithSpan_NotAppliedToFatalEvent() throws {
        // Arrange
        let scope = fixture.scope
        scope.span = SentryTracer(transactionContext: TransactionContext(name: "", operation: ""), hub: nil)
        let event = fixture.eventWithCrash

        // Act
        let eventId = fixture.getSut().captureFatalEvent(event, with: fixture.session, with: scope)

        // Assert
        eventId.assertIsNotEmpty()
        let capturedEvent = try XCTUnwrap(fixture.transportAdapter.sentEventsWithSessionTraceState.last?.event)

        XCTAssertNil(capturedEvent.context?["trace"])
    }

    func testCaptureCrash_DoesntOverideStacktraceFor() throws {
        let event = TestData.event
        event.threads = nil
        event.debugMeta = nil

        fixture.getSut().captureFatalEvent(event, with: fixture.scope)

        let actual = try lastSentEvent()
        XCTAssertNil(actual.threads)
        XCTAssertNil(actual.debugMeta)
    }

    func testCaptureCrash_NoExtraContext() throws {
        // Arrange
        let event = TestData.event
        let expectedMyContext = ["context": "value"]
        event.context = ["my": expectedMyContext]

        // Act
        fixture.getSut().captureFatalEvent(event, with: fixture.scope)

        // Assert
        let actual = try lastSentEvent()
        XCTAssertEqual(actual.context?.count, 1)
        XCTAssertEqual(actual.context?["my"] as? [String: String], expectedMyContext)
    }

    func testCaptureEvent_AddCurrentMemoryStorageAndCPUCoreCount() throws {

        let sut = fixture.getSut()
        fixture.processWrapper.overrides.processorCount = 12

        sut.capture(event: TestData.event)

        let actual = try lastSentEvent()
        let eventFreeMemory = actual.context?["device"]?[SentryDeviceContextFreeMemoryKey] as? Int
        XCTAssertEqual(eventFreeMemory, 123_456)

        let eventAppMemory = actual.context?["app"]?["app_memory"] as? Int
        XCTAssertEqual(eventAppMemory, 234_567)

        let cpuCoreCount = actual.context?["device"]?["processor_count"] as? Int
        XCTAssertEqual(fixture.processWrapper.processorCount, cpuCoreCount)
    }

#if os(iOS)
    func testCaptureEvent_DeviceProperties() throws {
        fixture.getSut().capture(event: TestData.event)

        let actual = try lastSentEvent()
        let deviceContext = try XCTUnwrap(actual.context?["device"] as? [String: Any])
        let orientation = try XCTUnwrap(deviceContext["orientation"] as? String)
        XCTAssertEqual(orientation, "portrait")

        let charging = try XCTUnwrap(deviceContext["charging"] as? Bool)
        XCTAssertEqual(charging, true)

        let batteryLevel = try XCTUnwrap(deviceContext["battery_level"] as? Int)
        XCTAssertEqual(batteryLevel, 60)

        let thermalState = try XCTUnwrap(deviceContext["thermal_state"] as? String)
        XCTAssertEqual(thermalState, "nominal")
    }

    func testCaptureEvent_DeviceProperties_OtherValues() throws {
        fixture.deviceWrapper.internalOrientation = .landscapeLeft
        fixture.deviceWrapper.internalBatteryState = .full

        fixture.getSut().capture(event: TestData.event)

        let actual = try lastSentEvent()
        let orientation = actual.context?["device"]?["orientation"] as? String
        XCTAssertEqual(orientation, "landscape")

        let charging = try XCTUnwrap(actual.context?["device"]?["charging"] as? Bool)
        XCTAssertFalse(charging)
    }
#endif

    func testCaptureEvent_AddCurrentCulture() throws {
        fixture.getSut().capture(event: TestData.event)

        let actual = try lastSentEvent()
        let culture = actual.context?["culture"]

            let expectedCalendar = fixture.locale.localizedString(for: fixture.locale.calendar.identifier)
            XCTAssertEqual(culture?["calendar"] as? String, expectedCalendar)
            XCTAssertEqual(culture?["display_name"] as? String, fixture.locale.localizedString(forIdentifier: fixture.locale.identifier))

        XCTAssertEqual(culture?["locale"] as? String, fixture.locale.identifier)
        XCTAssertEqual(culture?["is_24_hour_format"] as? Bool, SentryLocale.timeIs24HourFormat())
        XCTAssertEqual(culture?["timezone"] as? String, fixture.timezone.identifier)
    }

    func testCaptureErrorWithUserInfo() throws {
        let expectedValue = "val"
        let error = NSError(domain: "domain", code: 0, userInfo: ["key": expectedValue])
        let eventId = fixture.getSut().capture(error: error,

 scope: fixture.scope)

        eventId.assertIsNotEmpty()
        let actual = try lastSentEvent()
        XCTAssertEqual(expectedValue, actual.context?["user info"]?["key"] as? String)
    }

#if os(iOS) || os(tvOS)
    func testCaptureEvent_CallsEventContextEnricher() throws {
        let event = TestData.event
        let contextData: [String: [String: Any]] = ["existing": ["key-1": "value-1"]]
        event.context = contextData

        var enrichedContext = contextData
        enrichedContext["app"] = ["in_foreground": true]
        fixture.eventContextEnricher.enrichWithAppStateReturnValue = enrichedContext

        fixture.getSut().capture(event: event)

        XCTAssertEqual(fixture.eventContextEnricher.enrichWithAppStateInvocations.count, 1)
        let passedContext = try XCTUnwrap(fixture.eventContextEnricher.enrichWithAppStateInvocations.first)
        XCTAssertEqual(passedContext["existing"] as? [String: String], ["key-1": "value-1"])

        let actual = try lastSentEvent()
        let appContext = try XCTUnwrap(actual.context?["app"] as? [String: Any])
        XCTAssertEqual(appContext["in_foreground"] as? Bool, true)
    }

    func testCaptureEvent_EventContextEnricherReceivesEmptyDictWhenContextIsNil() throws {
        let event = TestData.event
        event.context = nil

        fixture.eventContextEnricher.enrichWithAppStateReturnValue = ["app": ["enriched": true]]

        fixture.getSut().capture(event: event)

        XCTAssertEqual(fixture.eventContextEnricher.enrichWithAppStateInvocations.count, 1)
        let passedContext = try XCTUnwrap(fixture.eventContextEnricher.enrichWithAppStateInvocations.first)
        XCTAssertTrue(passedContext.isEmpty)
    }
#endif

    func testCaptureExceptionWithoutAttachStacktrace() throws {
        let eventId = fixture.getSut(configureOptions: { options in
            options.attachStacktrace = false
        }).capture(exception: exception, scope: fixture.scope)

        eventId.assertIsNotEmpty()
        let actual = try lastSentEventWithAttachment()
        try assertValidExceptionEvent(actual)
    }

    func testCaptureException_IncreasesSessionErrors() throws {
        let sut = fixture.getSut()
        let sessionDelegate = SentryTestSessionDelegate { self.fixture.session }
        sut.sessionDelegate = sessionDelegate
        let eventId = sut.capture(exception: exception, scope: fixture.scope)

        eventId.assertIsNotEmpty()
        XCTAssertNotNil(fixture.transportAdapter.sentEventsWithSessionTraceState.last)
        if let eventWithSessionArguments = fixture.transportAdapter.sentEventsWithSessionTraceState.last {
            try assertValidExceptionEvent(eventWithSessionArguments.event)
            XCTAssertEqual(fixture.session, eventWithSessionArguments.session)
            XCTAssertEqual([TestData.dataAttachment], eventWithSessionArguments.attachments)
        }
    }

    func testCaptureException_WithBeforeSendReturnsNil() throws {
        let sessionBlockExpectation = expectation(description: "session block does not get called")
        sessionBlockExpectation.isInverted = true

        let sut = fixture.getSut(configureOptions: { options in
            options.beforeSend = { _ in return nil }
        })
        let sessionDelegate = SentryTestSessionDelegate {
            // This should NOT be called
            sessionBlockExpectation.fulfill()
            return self.fixture.session
        }
        sut.sessionDelegate = sessionDelegate
        let eventId = sut.capture(exception: exception, scope: fixture.scope)
        wait(for: [sessionBlockExpectation], timeout: 0.2)

        eventId.assertIsEmpty()
    }

    func testCaptureExceptionWithUserInfo() throws {
        let expectedValue = "val"
        let exception = NSException(name: NSExceptionName("exception"), reason: "reason", userInfo: ["key": expectedValue])
        let eventId = fixture.getSut().capture(exception: exception, scope: fixture.scope)

        eventId.assertIsNotEmpty()
        let actual = try lastSentEventWithAttachment()
        let context = try XCTUnwrap(actual.context)
        let userInfo = try XCTUnwrap(context["user info"])
        XCTAssertEqual(expectedValue, userInfo["key"] as? String)
    }

    func testScopeIsNotNil() throws {
        let eventId = fixture.getSut().capture(message: fixture.messageAsString, scope: fixture.scope)

        eventId.assertIsNotEmpty()
        let actual = try lastSentEventWithAttachment()
        XCTAssertEqual(fixture.environment, actual.environment)
    }

    func testCaptureSession() throws {
        let session = SentrySession(releaseName: "release", distinctId: "some-id")
        fixture.getSut().capture(session: session)

        XCTAssertNotNil(fixture.transport.sentEnvelopes)
        let actual = try XCTUnwrap(fixture.transport.sentEnvelopes.last)
        XCTAssertEqual(1, actual.items.count)
        XCTAssertEqual("session", try XCTUnwrap(actual.items.first).header.type)
    }

    func testCaptureSessionWithoutReleaseName() {
        let session = SentrySession(releaseName: "", distinctId: "some-id")

        fixture.getSut().capture(session: session)
        let sut = fixture.getSut()
        let sessionDelegate = SentryTestSessionDelegate { session }
        sut.sessionDelegate = sessionDelegate

        sut.capture(exception: exception, scope: Scope())
            .assertIsNotEmpty()
        sut.captureFatalEvent(fixture.event, with: session, with: Scope())
            .assertIsNotEmpty()

        // No sessions sent
        XCTAssertTrue(fixture.transport.sentEnvelopes.isEmpty)
        XCTAssertEqual(0, fixture.transportAdapter.sentEventsWithSessionTraceState.count)
        XCTAssertEqual(2, fixture.transportAdapter.sendEventWithTraceStateInvocations.count)
    }

    func testBeforeSendReturnsNil_EventNotSent() {
        beforeSendReturnsNil { $0.capture(message: fixture.messageAsString) }

        assertNoEventSent()
    }

    func testBeforeSendReturnsNil_LostEventRecorded() {
        beforeSendReturnsNil { $0.capture(message: fixture.messageAsString) }

        assertLostEventRecorded(category: .error, reason: .beforeSend)
    }

    func testBeforeSendReturnsNilForTransaction_TransactionNotSend() {
        beforeSendTransactionReturnsNil { $0.capture(event: fixture.transaction) }

        assertLostEventRecorded(category: .transaction, reason: .beforeSend)
    }

    func testBeforeSendReturnsNilForTransaction_LostEventRecorded() {
        beforeSendTransactionReturnsNil { $0.capture(event: fixture.transaction) }

        assertLostEventRecorded(category: .transaction, reason: .beforeSend)
    }

    func testCaptureTransaction_whenTracerIsUnbound_shouldAllowFilteringByTraceOperation() throws {
#if !SDK_V10
        throw XCTSkip("Test skipped for non SDK_V10")
#else
        // -- Arrange --
        let scope = Scope()
        let tracer = SentryTracer(transactionContext: TransactionContext(name: "Tap", operation: "ui.action.click"), hub: nil)
        tracer.finish()
        let transaction = Transaction(trace: tracer, children: [])
        scope.span = tracer
        scope.span = nil
        var callbackCalled = false
        let sut = fixture.getSut(configureOptions: { options in
            options.beforeSendTransaction = { event, _ in
                callbackCalled = true
                return event.context?["trace"]?["op"] as? String == "ui.action.click" ? nil : event
            }
        })

        // -- Act --
        let eventId = sut.capture(event: transaction, scope: scope)

        // -- Assert --
        XCTAssertTrue(callbackCalled)
        XCTAssertEqual(eventId, SentryId.empty)
        assertNoEventSent()
        assertLostEventRecorded(category: .transaction, reason: .beforeSend)
#endif // !SDK_V10
    }

    func testCaptureTransaction_whenTracerIsUnbound_shouldPreserveLegacyBeforeSendContext() throws {
#if SDK_V10
        throw XCTSkip("Test skipped for SDK_V10")
#else
        // -- Arrange --
        let scope = Scope()
        let tracer = SentryTracer(transactionContext: TransactionContext(name: "Tap", operation: "ui.action.click"), hub: nil)
        tracer.finish()
        let transaction = Transaction(trace: tracer, children: [])
        scope.span = tracer
        scope.span = nil
        var callbackTrace: [String: Any]?
        let sut = fixture.getSut(configureOptions: { options in
            options.beforeSend = { event in
                callbackTrace = event.context?["trace"]
                return event
            }
        })

        // -- Act --
        sut.capture(event: transaction, scope: scope)

        // -- Assert --
        let trace = try XCTUnwrap(callbackTrace)
        XCTAssertNil(trace["op"])
        XCTAssertEqual(trace["trace_id"] as? String, scope.propagationContext.traceId.sentryIdString)
        XCTAssertEqual(trace["span_id"] as? String, scope.propagationContext.spanId.sentrySpanIdString)
        XCTAssertIdentical(transaction, try lastSentEvent())
#endif // SDK_V10
    }

    func testCaptureTransaction_whenBeforeSendIsSet_shouldNotInvokeBeforeSend() throws {
#if !SDK_V10
        throw XCTSkip("Test skipped for non SDK_V10")
#else
        // -- Arrange --
        var beforeSendCalled = false
        let sut = fixture.getSut(configureOptions: { options in
            options.beforeSend = { event in
                beforeSendCalled = true
                return event
            }
        })

        // -- Act --
        sut.capture(event: fixture.transaction)

        // -- Assert --
        XCTAssertFalse(beforeSendCalled)
#endif // !SDK_V10
    }

    func testCaptureMessage_whenBeforeSendTransactionIsSet_shouldNotInvokeBeforeSendTransaction() throws {
#if !SDK_V10
        throw XCTSkip("Test skipped for non SDK_V10")
#else
        // -- Arrange --
        var beforeSendTransactionCalled = false
        let sut = fixture.getSut(configureOptions: { options in
            options.beforeSendTransaction = { event, _ in
                beforeSendTransactionCalled = true
                return event
            }
        })

        // -- Act --
        sut.capture(message: fixture.messageAsString)

        // -- Assert --
        XCTAssertFalse(beforeSendTransactionCalled)
#endif // !SDK_V10
    }

    func testCaptureTransaction_whenBeforeSendTransactionReturnsTransaction_shouldSendTransaction() throws {
#if !SDK_V10
        throw XCTSkip("Test skipped for non SDK_V10")
#else
        // -- Arrange --
        let returnedTransaction = Transaction(trace: fixture.trace, children: [])
        let sut = fixture.getSut(configureOptions: { options in
            options.beforeSendTransaction = { (_: Transaction, _: Hint) -> Transaction? in returnedTransaction }
        })

        // -- Act --
        sut.capture(event: fixture.transaction)

        // -- Assert --
        XCTAssertIdentical(returnedTransaction, try lastSentEvent())
#endif // !SDK_V10
    }

    func testBeforeSendReturnsNewEvent_NewEventSent() throws {
        let newEvent = Event()
        let releaseName = "1.0.0"
        let eventId = fixture.getSut(configureOptions: { options in
            options.beforeSend = { _ in
                newEvent
            }
            options.releaseName = releaseName
        }).capture(message: fixture.messageAsString)

        XCTAssertEqual(newEvent.eventId, eventId)
        let actual = try lastSentEvent()
        XCTAssertEqual(newEvent.eventId, actual.eventId)
        XCTAssertNil(actual.releaseName)
    }

    func testBeforeSendModifiesEvent_ModifiedEventSent() throws {
        fixture.getSut(configureOptions: { options in
            options.beforeSend = { event in
                event.threads = []
                event.debugMeta = []
                return event
            }
            options.attachStacktrace = true
        }).capture(message: fixture.messageAsString)

        let actual = try lastSentEvent()
        XCTAssertEqual([], actual.debugMeta)
        XCTAssertEqual([], actual.threads)
    }

    // MARK: - beforeSendTransaction hint

    func testCaptureTransaction_whenScopeHasAttachments_shouldReceiveThemInBeforeSendTransactionHint() throws {
#if !SDK_V10
        throw XCTSkip("Test skipped for non SDK_V10")
#else
        // -- Arrange --
        let scopeAttachment = Attachment(data: Data("scope-data".utf8), filename: "scope.txt")
        let scope = Scope()
        scope.addAttachment(scopeAttachment)
        var receivedAttachments = [Attachment]()
        let sut = fixture.getSut(configureOptions: { options in
            options.beforeSendTransaction = { transaction, hint in
                receivedAttachments = hint.attachments
                return transaction
            }
        })

        // -- Act --
        sut.capture(event: fixture.transaction, scope: scope)

        // -- Assert --
        XCTAssertTrue(receivedAttachments.contains(scopeAttachment))
#endif // !SDK_V10
    }

    func testCaptureTransaction_whenBeforeSendTransactionAddsAttachment_shouldIncludeInSentEnvelope() throws {
#if !SDK_V10
        throw XCTSkip("Test skipped for non SDK_V10")
#else
        // -- Arrange --
        let scopeAttachment = Attachment(data: Data("scope-data".utf8), filename: "scope.txt")
        let scope = Scope()
        scope.addAttachment(scopeAttachment)
        let hintAttachment = Attachment(data: Data("hint-data".utf8), filename: "hint.txt")
        let sut = fixture.getSut(configureOptions: { options in
            options.beforeSendTransaction = { transaction, hint in
                hint.attachments.append(hintAttachment)
                return transaction
            }
        })

        // -- Act --
        sut.capture(event: fixture.transaction, scope: scope)

        // -- Assert --
        let sentAttachments = fixture.transportAdapter.sendEventWithTraceStateInvocations.first?.attachments ?? []
        XCTAssertTrue(sentAttachments.contains(hintAttachment))
        XCTAssertTrue(sentAttachments.contains(scopeAttachment))
#endif // !SDK_V10
    }

    func testCaptureTransaction_whenBeforeSendTransactionRemovesAttachment_shouldNotIncludeInSentEnvelope() throws {
#if !SDK_V10
        throw XCTSkip("Test skipped for non SDK_V10")
#else
        // -- Arrange --
        let scopeAttachment = Attachment(data: Data("scope-data".utf8), filename: "scope.txt")
        let scope = Scope()
        scope.addAttachment(scopeAttachment)
        let sut = fixture.getSut(configureOptions: { options in
            options.beforeSendTransaction = { transaction, hint in
                hint.attachments.removeAll { $0 === scopeAttachment }
                return transaction
            }
        })

        // -- Act --
        sut.capture(event: fixture.transaction, scope: scope)

        // -- Assert --
        let sentAttachments = fixture.transportAdapter.sendEventWithTraceStateInvocations.first?.attachments ?? []
        XCTAssertTrue(sentAttachments.isEmpty)
#endif // !SDK_V10
    }

    func testCaptureTransaction_whenHintPassed_shouldFlowToBeforeSendTransaction() throws {
#if !SDK_V10
        throw XCTSkip("Test skipped for non SDK_V10")
#else
        // -- Arrange --
        var receivedHint: Hint?
        let sut = fixture.getSut(configureOptions: { options in
            options.beforeSendTransaction = { transaction, hint in
                receivedHint = hint
                return transaction
            }
        })
        let hint = Hint()
        hint.setHintValue("user-value", forKey: "custom-key")

        // -- Act --
        sut.capture(event: fixture.transaction, scope: Scope(), hint: hint)

        // -- Assert --
        let received = try XCTUnwrap(receivedHint)
        XCTAssertIdentical(received, hint)
        XCTAssertEqual(received.hintValue(forKey: "custom-key") as? String, "user-value")
#endif // !SDK_V10
    }

    func testFinishTracer_whenBeforeSendTransactionIsSet_shouldReceiveHintWithScopeAttachments() throws {
#if !SDK_V10
        throw XCTSkip("Test skipped for non SDK_V10")
#else
        // -- Arrange --
        let scopeAttachment = Attachment(data: Data("scope-data".utf8), filename: "scope.txt")
        let scope = Scope()
        scope.addAttachment(scopeAttachment)
        var receivedAttachments: [Attachment]?
        let sut = fixture.getSut(configureOptions: { options in
            options.tracesSampleRate = 1.0
            options.beforeSendTransaction = { transaction, hint in
                receivedAttachments = hint.attachments
                return transaction
            }
        })
        let hub = SentryHubInternal(
            client: sut,
            andScope: scope,
            activeCrashReporterState: TestSentryCrashReporterState(),
            scopeContextEnricher: TestSentryScopeContextEnricher(),
            andDispatchQueue: fixture.dispatchQueue
        )
        let tracer = hub.startTransaction(transactionContext: TransactionContext(
            name: "Tap",
            operation: "ui.action.click",
            sampled: .yes,
            sampleRate: nil,
            sampleRand: nil
        ))

        // -- Act --
        tracer.finish()

        // -- Assert --
        XCTAssertEqual(try XCTUnwrap(receivedAttachments), [scopeAttachment])
        XCTAssertEqual(fixture.transportAdapter.sendEventWithTraceStateInvocations.count, 1)
        let sentAttachments = fixture.transportAdapter.sendEventWithTraceStateInvocations.first?.attachments ?? []
        XCTAssertEqual(sentAttachments, [scopeAttachment])
#endif // !SDK_V10
    }

    func testFinishTracer_whenBeforeSendTransactionReturnsNil_shouldNotSendTransactionOrAttachments() throws {
#if !SDK_V10
        throw XCTSkip("Test skipped for non SDK_V10")
#else
        // -- Arrange --
        let scope = Scope()
        scope.addAttachment(Attachment(data: Data("scope-data".utf8), filename: "scope.txt"))
        var callbackCalled = false
        let sut = fixture.getSut(configureOptions: { options in
            options.tracesSampleRate = 1.0
            options.beforeSendTransaction = { _, _ in
                callbackCalled = true
                return nil
            }
        })
        let hub = SentryHubInternal(
            client: sut,
            andScope: scope,
            activeCrashReporterState: TestSentryCrashReporterState(),
            scopeContextEnricher: TestSentryScopeContextEnricher(),
            andDispatchQueue: fixture.dispatchQueue
        )
        let tracer = hub.startTransaction(transactionContext: TransactionContext(
            name: "Tap",
            operation: "ui.action.click",
            sampled: .yes,
            sampleRate: nil,
            sampleRand: nil
        ))

        // -- Act --
        tracer.finish()

        // -- Assert --
        XCTAssertTrue(callbackCalled)
        assertNoEventSent()
        assertLostEventRecorded(category: .transaction, reason: .beforeSend)
#endif // !SDK_V10
    }

    // MARK: - beforeSendWithHint

    @available(*, deprecated, message: "Testing deprecated beforeSendWithHint API")
    func testBeforeSendWithHint_whenCaptureError_shouldReceiveOriginalError() throws {
        // -- Arrange --
        let error = NSError(domain: "test", code: 42)
        var receivedHint: Hint?
        let sut = fixture.getSut(configureOptions: { options in
            options.beforeSendWithHint = { event, hint in
                receivedHint = hint
                return event
            }
        })

        // -- Act --
        sut.capture(error: error, scope: Scope())

        // -- Assert --
        let hint = try XCTUnwrap(receivedHint)
        let originalError = try XCTUnwrap(hint.originalError as NSError?)
        XCTAssertEqual(originalError.domain, "test")
        XCTAssertEqual(originalError.code, 42)
        XCTAssertNil(hint.originalException)
    }

    @available(*, deprecated, message: "Testing deprecated beforeSendWithHint API")
    func testBeforeSendWithHint_whenCaptureException_shouldReceiveOriginalException() throws {
        // -- Arrange --
        let exception = NSException(name: .genericException, reason: "test reason")
        var receivedHint: Hint?
        let sut = fixture.getSut(configureOptions: { options in
            options.beforeSendWithHint = { event, hint in
                receivedHint = hint
                return event
            }
        })

        // -- Act --
        sut.capture(exception: exception, scope: Scope())

        // -- Assert --
        let hint = try XCTUnwrap(receivedHint)
        XCTAssertEqual(hint.originalException, exception)
        XCTAssertNil(hint.originalError)
    }

    @available(*, deprecated, message: "Testing deprecated beforeSendWithHint API")
    func testBeforeSendWithHint_whenCaptureMessage_shouldReceiveEmptyHint() throws {
        // -- Arrange --
        var receivedHint: Hint?
        let sut = fixture.getSut(configureOptions: { options in
            options.beforeSendWithHint = { event, hint in
                receivedHint = hint
                return event
            }
        })

        // -- Act --
        sut.capture(message: fixture.messageAsString)

        // -- Assert --
        let hint = try XCTUnwrap(receivedHint)
        XCTAssertNil(hint.originalError)
        XCTAssertNil(hint.originalException)
    }

    @available(*, deprecated, message: "Testing deprecated beforeSendWithHint API")
    func testBeforeSendWithHint_shouldTakePrecedenceOverBeforeSend() throws {
        // -- Arrange --
        var beforeSendCalled = false
        var beforeSendWithHintCalled = false
        let sut = fixture.getSut(configureOptions: { options in
            options.beforeSend = { event in
                beforeSendCalled = true
                return event
            }
            options.beforeSendWithHint = { event, _ in
                beforeSendWithHintCalled = true
                return event
            }
        })

        // -- Act --
        sut.capture(message: fixture.messageAsString)

        // -- Assert --
        XCTAssertTrue(beforeSendWithHintCalled)
        XCTAssertFalse(beforeSendCalled)
    }

    func testBeforeSend_whenWithHintIsNil_shouldStillWork() throws {
        // -- Arrange --
        var beforeSendCalled = false
        let sut = fixture.getSut(configureOptions: { options in
            options.beforeSend = { event in
                beforeSendCalled = true
                return event
            }
        })

        // -- Act --
        sut.capture(message: fixture.messageAsString)

        // -- Assert --
        XCTAssertTrue(beforeSendCalled)
    }

    @available(*, deprecated, message: "Testing deprecated beforeSendWithHint API")
    func testBeforeSendWithHint_whenReturnsNil_shouldDropEvent() {
        // -- Arrange --
        let sut = fixture.getSut(configureOptions: { options in
            options.beforeSendWithHint = { _, _ in nil }
        })

        // -- Act --
        sut.capture(message: fixture.messageAsString)

        // -- Assert --
        assertNoEventSent()
    }

    @available(*, deprecated, message: "Testing deprecated beforeSendWithHint API")
    func testBeforeSendWithHint_whenAddingAttachments_shouldIncludeInSentEnvelope() throws {
        // -- Arrange --
        let scopeAttachment = Attachment(data: Data("scope-data".utf8), filename: "scope.txt")
        let scope = Scope()
        scope.addAttachment(scopeAttachment)
        let hintAttachment = Attachment(data: Data("hint-data".utf8), filename: "hint.txt")
        let sut = fixture.getSut(configureOptions: { options in
            options.beforeSendWithHint = { event, hint in
                hint.attachments.append(hintAttachment)
                return event
            }
        })

        // -- Act --
        sut.capture(event: Event(), scope: scope)

        // -- Assert --
        let sentAttachments = fixture.transportAdapter.sendEventWithTraceStateInvocations.first?.attachments ?? []
        XCTAssertTrue(sentAttachments.contains(hintAttachment))
        XCTAssertTrue(sentAttachments.contains(scopeAttachment))
    }

    @available(*, deprecated, message: "Testing deprecated beforeSendWithHint API")
    func testBeforeSendWithHint_whenScopeHasAttachments_shouldReceiveThemInHint() throws {
        // -- Arrange --
        let scopeAttachment = Attachment(data: Data("scope-data".utf8), filename: "scope.txt")
        let scope = Scope()
        scope.addAttachment(scopeAttachment)
        var receivedAttachments = [Attachment]()
        let sut = fixture.getSut(configureOptions: { options in
            options.beforeSendWithHint = { event, hint in
                receivedAttachments = hint.attachments
                return event
            }
        })

        // -- Act --
        sut.capture(event: Event(), scope: scope)

        // -- Assert --
        XCTAssertTrue(receivedAttachments.contains(scopeAttachment))
    }

    @available(*, deprecated, message: "Testing deprecated beforeSendWithHint API")
    func testBeforeSendWithHint_whenRemovingAttachments_shouldNotIncludeInSentEnvelope() throws {
        // -- Arrange --
        let scopeAttachment = Attachment(data: Data("scope-data".utf8), filename: "scope.txt")
        let scope = Scope()
        scope.addAttachment(scopeAttachment)
        let sut = fixture.getSut(configureOptions: { options in
            options.beforeSendWithHint = { event, hint in
                hint.attachments.removeAll { $0 === scopeAttachment }
                return event
            }
        })

        // -- Act --
        sut.capture(event: Event(), scope: scope)

        // -- Assert --
        let sentAttachments = fixture.transportAdapter.sendEventWithTraceStateInvocations.first?.attachments ?? []
        XCTAssertFalse(sentAttachments.contains(scopeAttachment))
        XCTAssertTrue(sentAttachments.isEmpty)
    }

    @available(*, deprecated, message: "Testing deprecated beforeSendWithHint API")
    func testCaptureEventWithHint_userProvidedHintFlowsToBeforeSendWithHint() throws {
        // -- Arrange --
        var receivedHint: Hint?
        let sut = fixture.getSut(configureOptions: { options in
            options.beforeSendWithHint = { event, hint in
                receivedHint = hint
                return event
            }
        })
        let hint = Hint()
        hint.setHintValue("user-value", forKey: "custom-key")

        // -- Act --
        sut.capture(event: Event(), scope: Scope(), hint: hint)

        // -- Assert --
        let received = try XCTUnwrap(receivedHint)
        XCTAssertEqual(received.hintValue(forKey: "custom-key") as? String, "user-value")
    }

    @available(*, deprecated, message: "Testing deprecated beforeSendWithHint API")
    func testCaptureErrorWithHint_userProvidedHintFlowsToBeforeSendWithHint() throws {
        // -- Arrange --
        let error = NSError(domain: "test", code: 7)
        var receivedHint: Hint?
        let sut = fixture.getSut(configureOptions: { options in
            options.beforeSendWithHint = { event, hint in
                receivedHint = hint
                return event
            }
        })
        let hint = Hint()
        hint.setHintValue(42, forKey: "retry-count")

        // -- Act --
        sut.capture(error: error, scope: Scope(), hint: hint)

        // -- Assert --
        let received = try XCTUnwrap(receivedHint)
        XCTAssertEqual(received.hintValue(forKey: "retry-count") as? Int, 42)
        let originalError = try XCTUnwrap(received.originalError as NSError?)
        XCTAssertEqual(originalError.domain, "test")
        XCTAssertEqual(originalError.code, 7)
    }

    @available(*, deprecated, message: "Testing deprecated beforeSendWithHint API")
    func testCaptureExceptionWithHint_userProvidedHintFlowsToBeforeSendWithHint() throws {
        // -- Arrange --
        let exception = NSException(name: .genericException, reason: "test")
        var receivedHint: Hint?
        let sut = fixture.getSut(configureOptions: { options in
            options.beforeSendWithHint = { event, hint in
                receivedHint = hint
                return event
            }
        })
        let hint = Hint()
        hint.setHintValue(true, forKey: "is-retry")

        // -- Act --
        sut.capture(exception: exception, scope: Scope(), hint: hint)

        // -- Assert --
        let received = try XCTUnwrap(receivedHint)
        XCTAssertEqual(received.hintValue(forKey: "is-retry") as? Bool, true)
        XCTAssertEqual(received.originalException, exception)
    }

    @available(*, deprecated, message: "Testing deprecated beforeSendWithHint API")
    func testCaptureMessageWithHint_userProvidedHintFlowsToBeforeSendWithHint() throws {
        // -- Arrange --
        var receivedHint: Hint?
        let sut = fixture.getSut(configureOptions: { options in
            options.beforeSendWithHint = { event, hint in
                receivedHint = hint
                return event
            }
        })
        let hint = Hint()
        hint.setHintValue("source-module", forKey: "origin")

        // -- Act --
        sut.capture(message: "test message", scope: Scope(), hint: hint)

        // -- Assert --
        let received = try XCTUnwrap(receivedHint)
        XCTAssertEqual(received.hintValue(forKey: "origin") as? String, "source-module")
        XCTAssertNil(received.originalError)
        XCTAssertNil(received.originalException)
    }

    @available(*, deprecated, message: "Testing deprecated beforeSendWithHint API")
    func testBeforeSendWithHint_shouldReceiveProcessorAttachments() throws {
        // -- Arrange --
        let processorAttachment = Attachment(data: Data("screenshot".utf8), filename: "screenshot.png")
        var receivedAttachments = [Attachment]()
        let sut = fixture.getSut(configureOptions: { options in
            options.beforeSendWithHint = { event, hint in
                receivedAttachments = hint.attachments
                return event
            }
        })
        let processor = TestAttachmentProcessor { atts, _ in
            var result = atts
            result.append(processorAttachment)
            return result
        }
        sut.addAttachmentProcessor(processor)

        let event = Event(level: .error)
        event.exceptions = [Exception(value: "test", type: "test")]

        // -- Act --
        sut.capture(event: event, scope: Scope())

        // -- Assert --
        XCTAssertTrue(receivedAttachments.contains(processorAttachment))
    }

    @available(*, deprecated, message: "Testing deprecated beforeSendWithHint API")
    func testBeforeSendWithHint_removingProcessorAttachment_shouldNotSend() throws {
        // -- Arrange --
        let processorAttachment = Attachment(data: Data("screenshot".utf8), filename: "screenshot.png")
        let sut = fixture.getSut(configureOptions: { options in
            options.beforeSendWithHint = { event, hint in
                hint.attachments.removeAll { $0 === processorAttachment }
                return event
            }
        })
        let processor = TestAttachmentProcessor { atts, _ in
            var result = atts
            result.append(processorAttachment)
            return result
        }
        sut.addAttachmentProcessor(processor)

        let event = Event(level: .error)
        event.exceptions = [Exception(value: "test", type: "test")]

        // -- Act --
        sut.capture(event: event, scope: Scope())

        // -- Assert --
        let sentAttachments = fixture.transportAdapter.sendEventWithTraceStateInvocations.first?.attachments ?? []
        XCTAssertFalse(sentAttachments.contains(processorAttachment))
    }

    func testBeforeSendTransaction_ReadTags() throws {
        // Arrange
        let transaction = fixture.transaction
        transaction.trace.setTag(value: "tracer-value", key: "tracer-key")
        let scope = Scope()
        scope.setTag(value: "event-value", key: "event-key")

        // Act
        fixture.getSut(configureOptions: { options in
            configureBeforeSendTransaction(options) { transaction in
                // Read tags - should return merged tags from tracer and event
                guard let tags = transaction.tags else {
                    XCTFail("Tags should not be nil")
                    return transaction
                }
                XCTAssertEqual(tags["tracer-key"], "tracer-value")
                XCTAssertEqual(tags["event-key"], "event-value")
                return transaction
            }
        }).capture(event: transaction, scope: scope)

        // Assert
        let actual = try lastSentEvent()
        let serialized = actual.serialize()
        let tags = try XCTUnwrap(serialized["tags"] as? [String: String])
        XCTAssertEqual(tags["tracer-key"], "tracer-value")
        XCTAssertEqual(tags["event-key"], "event-value")
    }

    func testBeforeSendTransaction_AddTags() throws {
        // Arrange
        let transaction = fixture.transaction
        transaction.trace.setTag(value: "existing-value", key: "existing-key")

        // Act
        fixture.getSut(configureOptions: { options in
            configureBeforeSendTransaction(options) { transaction in
                // Add new tag
                // Note: `transaction.tags?["key"] = "value"` is syntactic sugar that:
                // 1. Gets the dictionary (calls getter)
                // 2. Creates a mutable copy
                // 3. Modifies the copy
                // 4. Calls setter with the modified copy: `transaction.tags = modifiedDict`
                // This is why modifications persist - the setter is called!
                transaction.tags?["new-key"] = "new-value"
                return transaction
            }
        }).capture(event: transaction)

        // Assert
        let actual = try lastSentEvent()
        let serialized = actual.serialize()
        let tags = try XCTUnwrap(serialized["tags"] as? [String: String])
        XCTAssertEqual(tags["existing-key"], "existing-value")
        XCTAssertEqual(tags["new-key"], "new-value")
    }

    func testBeforeSendTransaction_ModifyTags() throws {
        // Arrange
        let transaction = fixture.transaction
        transaction.trace.setTag(value: "original-value", key: "tracer-key")
        let scope = Scope()
        scope.setTag(value: "original-event-value", key: "event-key")

        // Act
        fixture.getSut(configureOptions: { options in
            configureBeforeSendTransaction(options) { transaction in
                // Modify both tracer tag and event tag
                transaction.tags?["tracer-key"] = "modified-tracer-value"
                transaction.tags?["event-key"] = "modified-event-value"
                return transaction
            }
        }).capture(event: transaction, scope: scope)

        // Assert
        let actual = try lastSentEvent()
        let serialized = actual.serialize()
        let tags = try XCTUnwrap(serialized["tags"] as? [String: String])
        XCTAssertEqual(tags["tracer-key"], "modified-tracer-value")
        XCTAssertEqual(tags["event-key"], "modified-event-value")
    }

    func testBeforeSendTransaction_RemoveTags() throws {
        // Arrange
        let transaction = fixture.transaction
        transaction.trace.setTag(value: "tracer-value", key: "tracer-key")
        let scope = Scope()
        scope.setTag(value: "event-value", key: "event-key")

        // Act
        fixture.getSut(configureOptions: { options in
            configureBeforeSendTransaction(options) { transaction in
                // Remove both tracer tag and event tag
                transaction.tags?["tracer-key"] = nil
                transaction.tags?["event-key"] = nil
                return transaction
            }
        }).capture(event: transaction, scope: scope)

        // Assert
        let actual = try lastSentEvent()
        let serialized = actual.serialize()
        let tags = try XCTUnwrap(serialized["tags"] as? [String: String])
        XCTAssertNil(tags["tracer-key"])
        XCTAssertNil(tags["event-key"])
    }

    func testBeforeSendTransaction_ReplaceTags() throws {
        // Arrange
        let transaction = fixture.transaction
        transaction.trace.setTag(value: "tracer-value", key: "tracer-key")
        let scope = Scope()
        scope.setTag(value: "event-value", key: "event-key")

        // Act
        fixture.getSut(configureOptions: { options in
            configureBeforeSendTransaction(options) { transaction in
                // Replace all tags
                transaction.tags = ["replaced-key": "replaced-value"]
                return transaction
            }
        }).capture(event: transaction, scope: scope)

        // Assert
        let actual = try lastSentEvent()
        let serialized = actual.serialize()
        let tags = try XCTUnwrap(serialized["tags"] as? [String: String])
        XCTAssertEqual(tags.count, 1)
        XCTAssertEqual(tags["replaced-key"], "replaced-value")
        XCTAssertNil(tags["tracer-key"])
        XCTAssertNil(tags["event-key"])
    }

    func testBeforeSendTransaction_DictionarySubscriptAssignmentCallsSetter() throws {
        // Arrange
        // This test verifies that `transaction.tags?["key"] = "value"` actually calls the setter
        // In Swift, dictionary subscript assignment with optional chaining expands to:
        //   if var tags = transaction.tags {
        //       tags["key"] = "value"
        //       transaction.tags = tags  // <-- setter is called here!
        //   }
        let transaction = fixture.transaction
        transaction.trace.setTag(value: "original", key: "key")

        // Act - modify via subscript assignment
        fixture.getSut(configureOptions: { options in
            configureBeforeSendTransaction(options) { transaction in
                // This subscript assignment calls the setter under the hood
                transaction.tags?["key"] = "modified"
                transaction.tags?["new-key"] = "new-value"
                return transaction
            }
        }).capture(event: transaction)

        // Assert - verify the setter was called and changes persisted
        let actual = try lastSentEvent()
        let serialized = actual.serialize()
        let tags = try XCTUnwrap(serialized["tags"] as? [String: String])
        XCTAssertEqual(tags["key"], "modified", "Subscript assignment should call setter and persist changes")
        XCTAssertEqual(tags["new-key"], "new-value", "New tags added via subscript should persist")
    }

    func testBeforeSendSpanDitchOneSpan_OtherChangedSpanSent() throws {
        let spanOne = getSpan(operation: "operation.one", tracer: fixture.trace)
        let spanTwo = getSpan(operation: "operation.two", tracer: fixture.trace)
        let transaction = Transaction(trace: fixture.trace, children: [spanOne, spanTwo])

        fixture.getSut(configureOptions: { options in
            options.beforeSendSpan = { span in
                if span.operation == "operation.one" {
                    span.operation = "changed"
                    return span
                }
                return nil
            }
        }).capture(event: transaction)

        let actual = try lastSentEvent()
        let serialized = actual.serialize()
        let serializedSpans = try XCTUnwrap(serialized["spans"] as? [[String: Any]])
        XCTAssertEqual(1, serializedSpans.count)
        let serializedSpan = try XCTUnwrap(serializedSpans.first)
        XCTAssertEqual("changed", serializedSpan["op"] as? String)
    }

    func testBeforeSendSpanIsNil_SpansUntouched() throws {
        let tracer = fixture.trace
        let span = getSpan(operation: "operation", tracer: tracer)
        let transaction = Transaction(trace: fixture.trace, children: [span])
        fixture.getSut().capture(event: transaction)

        let actual = try lastSentEvent()
        let serialized = actual.serialize()
        let serializedSpans = try XCTUnwrap(serialized["spans"] as? [[String: Any]])
        XCTAssertEqual(1, serializedSpans.count)
        let serializedSpan = try XCTUnwrap(serializedSpans.first)
        XCTAssertEqual("operation", serializedSpan["op"] as? String)
    }

    /// Ensure that you can't start and finish new spans in the beforeSendSpan Callback
    func testBeforeSendSpan_StartSpan_ReturnsNoOpSpan() throws {
        let tracer = fixture.trace
        let span = getSpan(operation: "operation", tracer: tracer)
        tracer.finish()

        let transaction = Transaction(trace: tracer, children: [span])

        fixture.getSut(configureOptions: { options in
            options.beforeSendSpan = { span in
                let childSpan = span.startChild(operation: "op")

                XCTAssertTrue(childSpan.isKind(of: SentryNoOpSpan.self))

                return span
            }
        }).capture(event: transaction)

        let actual = try lastSentEvent()
        let serialized = actual.serialize()
        let serializedSpans = try XCTUnwrap(serialized["spans"] as? [[String: Any]])
        XCTAssertEqual(1, serializedSpans.count)
    }

    func testNoDsn_MessageNotSent() {
        let sut = fixture.getSutWithNoDsn()
        let eventId = sut.capture(message: fixture.messageAsString)
        eventId.assertIsEmpty()
        assertNothingSent()
    }

    func testDisabled_MessageNotSent() {
        let sut = fixture.getSutDisabledSdk()
        let eventId = sut.capture(message: fixture.messageAsString)
        eventId.assertIsEmpty()
        assertNothingSent()
    }

    func testNoDsn_ExceptionNotSent() {
        let sut = fixture.getSutWithNoDsn()
        let eventId = sut.capture(exception: exception)
        eventId.assertIsEmpty()
        assertNothingSent()
    }

    func testNoDsn_ErrorNotSent() {
        let sut = fixture.getSutWithNoDsn()
        let eventId = sut.capture(error: error)
        eventId.assertIsEmpty()
        assertNothingSent()
    }

    func testNoDsn_SessionsNotSent() {
        _ = SentryEnvelope(event: Event())
        fixture.getSut(configureOptions: { options in
            options.dsn = nil
        }).capture(session: fixture.session)

        assertNothingSent()
    }

    func testNoDsn_EventWithSessionsNotSent() {
        _ = SentryEnvelope(event: Event())
        let sut = fixture.getSut(configureOptions: { options in
            options.dsn = nil
        })
        let sessionDelegate = SentryTestSessionDelegate { self.fixture.session }
        sut.sessionDelegate = sessionDelegate
        let eventId = sut.captureFatalEvent(fixture.event, with: fixture.session, with: fixture.scope)

        eventId.assertIsEmpty()
        assertNothingSent()
    }

    func testNoDsn_ExceptionWithSessionsNotSent() {
        _ = SentryEnvelope(event: Event())
        let sut = fixture.getSut(configureOptions: { options in
            options.dsn = nil
        })
        let sessionDelegate = SentryTestSessionDelegate { self.fixture.session }
        sut.sessionDelegate = sessionDelegate
        let eventId = sut.capture(exception: self.exception, scope: fixture.scope)

        eventId.assertIsEmpty()
        assertNothingSent()
    }

    func testNoDsn_ErrorWithSessionsNotSent() {
        _ = SentryEnvelope(event: Event())
        let sut = fixture.getSut(configureOptions: { options in
            options.dsn = nil
        })
        let sessionDelegate = SentryTestSessionDelegate { self.fixture.session }
        sut.sessionDelegate = sessionDelegate
        let eventId = sut.capture(error: self.error, scope: fixture.scope)

        eventId.assertIsEmpty()
        assertNothingSent()
    }

    func testSampleRateNil_EventNotSampled() throws {
        try assertSampleRate(sampleRate: nil, randomValue: 0, isSampled: false)
    }

    func testSampleRateBiggerRandom_EventNotSampled() throws {
        try assertSampleRate(sampleRate: 0.5, randomValue: 0.49, isSampled: false)
    }

    func testSampleRateEqualsRandom_EventNotSampled() throws {
        try assertSampleRate(sampleRate: 0.5, randomValue: 0.5, isSampled: false)
    }

    func testSampleRateSmallerRandom_EventSampled() throws {
        try assertSampleRate(sampleRate: 0.50, randomValue: 0.51, isSampled: true)
    }

    func testSampleRateDoesNotImpactTransactions() throws {
        fixture.random.value = 0.51

        let eventId = fixture.getSut(configureOptions: { options in
            options.sampleRate = 0.00
        }).capture(event: fixture.transaction)

        eventId.assertIsNotEmpty()
        let actual = try lastSentEvent()
        XCTAssertEqual(eventId, actual.eventId)
    }

    func testEventSampled_RecordsLostEvent() {
        fixture.getSut(configureOptions: { options in
            options.sampleRate = 0.00
        }).capture(event: TestData.event)

        assertLostEventRecorded(category: .error, reason: .sampleRate)
    }

    func testEventDroppedByEventProcessor_RecordsLostEvent() {
        SentryDependencyContainer.sharedInstance().globalEventProcessor.add { _ in return nil }

        fixture.getSut().capture(message: fixture.messageAsString)

        assertLostEventRecorded(category: .error, reason: .eventProcessor)
    }

    func testTransactionDroppedByEventProcessor_RecordsLostEvent() {
        SentryDependencyContainer.sharedInstance().globalEventProcessor.add { _ in return nil }

        fixture.getSut().capture(event: fixture.transaction)

        assertLostEventRecorded(category: .transaction, reason: .eventProcessor)
    }

    func testRecordEventProcessorDroppingTransaction() {
        SentryDependencyContainer.sharedInstance().globalEventProcessor.add { _ in return nil }

        let transaction = Transaction(
            trace: fixture.trace,
            children: [
                fixture.trace.startChild(operation: "child1"),
                fixture.trace.startChild(operation: "child2"),
                fixture.trace.startChild(operation: "child3")
            ]
        )

        fixture.getSut().capture(event: transaction)

        assertLostEventWithCountRecorded(category: .span, reason: .eventProcessor, quantity: 4)
    }

    func testRecordEventProcessorDroppingPartiallySpans() {
        SentryDependencyContainer.sharedInstance().globalEventProcessor.add { event in
            if let transaction = event as? Transaction {
                transaction.spans = transaction.spans.filter {
                    $0.operation != "child2"
                }
                return transaction
            } else {
                return event
            }
        }

        let transaction = Transaction(
            trace: fixture.trace,
            children: [
                fixture.trace.startChild(operation: "child1"),
                fixture.trace.startChild(operation: "child2"),
                fixture.trace.startChild(operation: "child3")
            ]
        )

        fixture.getSut().capture(event: transaction)

        assertLostEventWithCountRecorded(category: .span, reason: .eventProcessor, quantity: 1)
    }

    func testRecordBeforeSendSpanDroppingPartiallySpans() {
        let transaction = Transaction(
            trace: fixture.trace,
            children: [
                fixture.trace.startChild(operation: "child1"),
                fixture.trace.startChild(operation: "child2"),
                fixture.trace.startChild(operation: "child3")
            ]
        )

        let numberOfSpansDropped: UInt = 2
        var dropped: UInt = 0
        fixture.getSut(configureOptions: { options in
            options.beforeSendSpan = { span in
                if dropped < numberOfSpansDropped {
                    dropped++
                    return nil
                } else {
                    return span
                }
            }
        }).capture(event: transaction)

        assertLostEventWithCountRecorded(category: .span, reason: .beforeSend, quantity: numberOfSpansDropped)
    }

    func testRecordBeforeSendDroppingTransaction() {
        let transaction = Transaction(
            trace: fixture.trace,
            children: [
                fixture.trace.startChild(operation: "child1"),
                fixture.trace.startChild(operation: "child2"),
                fixture.trace.startChild(operation: "child3")
            ]
        )

        fixture.getSut(configureOptions: { options in
            configureBeforeSendTransaction(options) { _ in nil }
        }).capture(event: transaction)

        assertLostEventWithCountRecorded(category: .span, reason: .beforeSend, quantity: 4)
    }

    func testRecordBeforeSendCorrectlyRecordsPartiallyDroppedSpans() {
        let transaction = Transaction(
            trace: fixture.trace,
            children: [
                fixture.trace.startChild(operation: "child1"),
                fixture.trace.startChild(operation: "child2"),
                fixture.trace.startChild(operation: "child3")
            ]
        )

        fixture.getSut(configureOptions: { options in
            configureBeforeSendTransaction(options) { transaction in
                transaction.spans = transaction.spans.filter {
                    $0.operation != "child2"
                }
                return transaction
            }
        }).capture(event: transaction)

        // transaction has 3 span children and we dropped 1 of them
        assertLostEventWithCountRecorded(category: .span, reason: .beforeSend, quantity: 1)
    }

    func testCombinedPartiallyDroppedSpans() {
        SentryDependencyContainer.sharedInstance().globalEventProcessor.add { event in
            if let transaction = event as? Transaction {
                transaction.spans = transaction.spans.filter {
                    $0.operation != "child1"
                }
                return transaction
            } else {
                return event
            }
        }

        let transaction = Transaction(
            trace: fixture.trace,
            children: [
                fixture.trace.startChild(operation: "child1"),
                fixture.trace.startChild(operation: "child2"),
                fixture.trace.startChild(operation: "child3")
            ]
        )

        fixture.getSut(configureOptions: { options in
            configureBeforeSendTransaction(options) { transaction in
                transaction.spans = transaction.spans.filter {
                    $0.operation != "child2"
                }
                return transaction
            }
            options.beforeSendSpan = { span in
                if span.operation == "child3" {
                    return nil
                } else {
                    return span
                }
            }
        }).capture(event: transaction)

        XCTAssertEqual(3, fixture.transport.recordLostEventsWithCount.count)

        // span dropped by beforeSendSpan
        XCTAssertEqual(fixture.transport.recordLostEventsWithCount.get(0)?.category, SentryDataCategory.span)
        XCTAssertEqual(fixture.transport.recordLostEventsWithCount.get(0)?.reason, SentryDiscardReason.beforeSend)
        XCTAssertEqual(fixture.transport.recordLostEventsWithCount.get(0)?.quantity, 1)

        // span dropped by beforeSend
        XCTAssertEqual(fixture.transport.recordLostEventsWithCount.get(1)?.category, SentryDataCategory.span)
        XCTAssertEqual(fixture.transport.recordLostEventsWithCount.get(1)?.reason, SentryDiscardReason.beforeSend)
        XCTAssertEqual(fixture.transport.recordLostEventsWithCount.get(1)?.quantity, 1)

        // span dropped by event processor
        XCTAssertEqual(fixture.transport.recordLostEventsWithCount.get(2)?.category, SentryDataCategory.span)
        XCTAssertEqual(fixture.transport.recordLostEventsWithCount.get(2)?.reason, SentryDiscardReason.eventProcessor)
        XCTAssertEqual(fixture.transport.recordLostEventsWithCount.get(2)?.quantity, 1)
    }

    func testNoDsn_FeedbackNotSent() {
        let sut = fixture.getSutWithNoDsn()
        sut.capture(feedback: fixture.feedback, scope: fixture.scope)
        assertNothingSent()
    }

    func testDisabled_FeedbackNotSent() {
        let sut = fixture.getSutDisabledSdk()
        sut.capture(feedback: fixture.feedback, scope: fixture.scope)
        assertNothingSent()
    }

    func testCaptureFeedback_withWhitespaceOnlyMessage_shouldNotSend() {
        let sut = fixture.getSut()
        let feedback = SentryFeedback(message: " \n\t ", name: nil, email: nil)

        sut.capture(feedback: feedback, scope: fixture.scope)

        assertNothingSent()
        assertLostEventRecorded(category: .feedback, reason: .insufficientData)
    }

    func testCaptureFeedback_withPythonWhitespaceControlOnlyMessage_shouldNotSend() {
        let sut = fixture.getSut()
        let feedback = SentryFeedback(message: "\u{1C}", name: nil, email: nil)

        sut.capture(feedback: feedback, scope: fixture.scope)

        assertNothingSent()
        assertLostEventRecorded(category: .feedback, reason: .insufficientData)
    }

    func testCaptureFeedback_withZeroWidthSpaceMessage_shouldSend() {
        let sut = fixture.getSut()
        let feedback = SentryFeedback(message: "\u{200B}", name: nil, email: nil)

        sut.capture(feedback: feedback, scope: fixture.scope)

        XCTAssertEqual(fixture.transportAdapter.sendEventWithTraceStateInvocations.count, 1)
        XCTAssertTrue(fixture.transport.recordLostEvents.isEmpty)
    }

    func testCaptureFeedback_withMessageOverMaximumScalarLength_shouldNotSend() {
        let sut = fixture.getSut()
        let feedback = SentryFeedback(
            message: String(repeating: "e\u{301}", count: 2_048) + "a",
            name: nil,
            email: nil
        )

        sut.capture(feedback: feedback, scope: fixture.scope)

        assertNothingSent()
        assertLostEventRecorded(category: .feedback, reason: .insufficientData)
    }

    func testCaptureFeedback_withMessageAtMaximumScalarLength_shouldSend() {
        let sut = fixture.getSut()
        let feedback = SentryFeedback(
            message: String(repeating: "e\u{301}", count: 2_048),
            name: nil,
            email: nil
        )

        sut.capture(feedback: feedback, scope: fixture.scope)

        XCTAssertEqual(fixture.transportAdapter.sendEventWithTraceStateInvocations.count, 1)
        XCTAssertTrue(fixture.transport.recordLostEvents.isEmpty)
    }

    func testCaptureFeedback_whenEventProcessorInvalidatesMessage_shouldNotSend() {
        let sut = fixture.getSut()
        SentryDependencyContainer.sharedInstance().globalEventProcessor.add { event in
            var feedbackContext = event.context?["feedback"] ?? [:]
            feedbackContext["message"] = "   "
            event.context?["feedback"] = feedbackContext
            return event
        }

        sut.capture(feedback: fixture.feedback, scope: fixture.scope)

        assertNothingSent()
        assertLostEventRecorded(category: .feedback, reason: .insufficientData)
    }

    func testCaptureFeedback_whenEventProcessorAddsInvalidAssociatedEventId_shouldNotSend() {
        let sut = fixture.getSut()
        SentryDependencyContainer.sharedInstance().globalEventProcessor.add { event in
            var feedbackContext = event.context?["feedback"] ?? [:]
            feedbackContext["associated_event_id"] = "not-a-uuid"
            event.context?["feedback"] = feedbackContext
            return event
        }

        sut.capture(feedback: fixture.feedback, scope: fixture.scope)

        assertNothingSent()
        assertLostEventRecorded(category: .feedback, reason: .insufficientData)
    }

    func testCaptureFeedback_whenEventProcessorRemovesFeedbackContext_shouldNotSend() {
        let sut = fixture.getSut()
        SentryDependencyContainer.sharedInstance().globalEventProcessor.add { event in
            event.context?.removeValue(forKey: "feedback")
            return event
        }

        sut.capture(feedback: fixture.feedback, scope: fixture.scope)

        assertNothingSent()
        assertLostEventRecorded(category: .feedback, reason: .insufficientData)
    }

    func testCaptureFeedback_whenEventProcessorReplacesMessageWithNonString_shouldNotSend() {
        let sut = fixture.getSut()
        SentryDependencyContainer.sharedInstance().globalEventProcessor.add { event in
            var feedbackContext = event.context?["feedback"] ?? [:]
            feedbackContext["message"] = 1
            event.context?["feedback"] = feedbackContext
            return event
        }

        sut.capture(feedback: fixture.feedback, scope: fixture.scope)

        assertNothingSent()
        assertLostEventRecorded(category: .feedback, reason: .insufficientData)
    }

    func testCaptureFeedback_whenEventProcessorAddsNonStringAssociatedEventId_shouldNotSend() {
        let sut = fixture.getSut()
        SentryDependencyContainer.sharedInstance().globalEventProcessor.add { event in
            var feedbackContext = event.context?["feedback"] ?? [:]
            feedbackContext["associated_event_id"] = 1
            event.context?["feedback"] = feedbackContext
            return event
        }

        sut.capture(feedback: fixture.feedback, scope: fixture.scope)

        assertNothingSent()
        assertLostEventRecorded(category: .feedback, reason: .insufficientData)
    }

    func testCaptureFeedback_whenEventProcessorAddsZeroUUIDAssociatedEventId_shouldSend() {
        let sut = fixture.getSut()
        SentryDependencyContainer.sharedInstance().globalEventProcessor.add { event in
            var feedbackContext = event.context?["feedback"] ?? [:]
            feedbackContext["associated_event_id"] = "00000000-0000-0000-0000-000000000000"
            event.context?["feedback"] = feedbackContext
            return event
        }

        sut.capture(feedback: fixture.feedback, scope: fixture.scope)

        XCTAssertEqual(fixture.transportAdapter.sendEventWithTraceStateInvocations.count, 1)
        XCTAssertTrue(fixture.transport.recordLostEvents.isEmpty)
    }

    func testCaptureFeedback_WithEmptyEventId() throws {
        let sut = fixture.getSut()
        XCTAssertTrue(fixture.transportAdapter.sendEventWithTraceStateInvocations.isEmpty)
        sut.capture(feedback: fixture.feedback, scope: fixture.scope)
        XCTAssertFalse(fixture.transportAdapter.sendEventWithTraceStateInvocations.isEmpty)
        let invocation = try XCTUnwrap(fixture.transportAdapter.sendEventWithTraceStateInvocations.first)
        let event: Event = invocation.0
        let feedbackContext = try XCTUnwrap(event.context?["feedback"])
        XCTAssertEqual(feedbackContext["message"] as? String, fixture.feedback.message)
        XCTAssertEqual(feedbackContext["name"] as? String, fixture.feedback.name)
        XCTAssertEqual(feedbackContext["contact_email"] as? String, fixture.feedback.email)
        XCTAssertEqual(feedbackContext["source"] as? String, fixture.feedback.source.serialize)
        XCTAssertEqual(feedbackContext["associated_event_id"] as? String, fixture.feedback.associatedEventId?.sentryIdString)
    }

    func testCaptureFeedback_whenScopeHasFeatureFlags_shouldExcludeFlags() throws {
        let sut = fixture.getSut()
        let scope = fixture.scope
        scope.addFeatureFlag(name: "checkout", result: true)

        sut.capture(feedback: fixture.feedback, scope: scope)

        let invocation = try XCTUnwrap(fixture.transportAdapter.sendEventWithTraceStateInvocations.first)
        let event: Event = invocation.0
        XCTAssertNil(event.context?["flags"])
    }

    func testDistIsSet() throws {
        let dist = "dist"
        let eventId = fixture.getSut(configureOptions: { options in
            options.dist = dist
        }).capture(message: fixture.messageAsString)

        eventId.assertIsNotEmpty()
        let actual = try lastSentEvent()
        XCTAssertEqual(dist, actual.dist)
    }

    func testEnvironmentDefaultToProduction() throws {
        let eventId = fixture.getSut().capture(message: fixture.messageAsString)

        eventId.assertIsNotEmpty()
        let actual = try lastSentEvent()
        XCTAssertEqual("production", actual.environment)
    }

    func testEnvironmentIsSetViaOptions() throws {
        let environment = "environment"
        let eventId = fixture.getSut(configureOptions: { options in
            options.environment = environment
        }).capture(message: fixture.messageAsString)

        eventId.assertIsNotEmpty()
        let actual = try lastSentEvent()
        XCTAssertEqual(environment, actual.environment)
    }

    func testEnvironmentIsSetInEventTakesPrecedenceOverOptions() throws {
        let optionsEnvironment = "environment"
        let event = Event()
        event.environment = "event"
        let scope = fixture.scope
        scope.setEnvironment("scope")
        let eventId = fixture.getSut(configureOptions: { options in
            options.environment = optionsEnvironment
        }).capture(event: event, scope: scope)

        eventId.assertIsNotEmpty()
        let actual = try lastSentEventWithAttachment()
        XCTAssertEqual("event", actual.environment)
    }

    func testEnvironmentIsSetInEventTakesPrecedenceOverScope() throws {
        let optionsEnvironment = "environment"
        let event = Event()
        event.environment = "event"
        let eventId = fixture.getSut(configureOptions: { options in
            options.environment = optionsEnvironment
        }).capture(event: event)

        eventId.assertIsNotEmpty()
        let actual = try lastSentEvent()
        XCTAssertEqual("event", actual.environment)
    }

    func testSetSDKIntegrations() throws {
        SentrySDK.start(options: Options())

        let eventId = fixture.getSut().capture(message: fixture.messageAsString)

        eventId.assertIsNotEmpty()

        var expectedIntegrations = ["AutoBreadcrumbTracking", "AutoSessionTracking", "Metrics", "NetworkTracking"]
        #if !SDK_V10
        if !SentryDependencyContainer.sharedInstance().debuggerStatusProvider.isBeingTraced {
            expectedIntegrations = ["ANRTracking"] + expectedIntegrations
        }
        #endif
        #if SDK_V10
        expectedIntegrations.append("KSCrash")
        #else
        expectedIntegrations.append("Crash")
        #endif
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SDK_V10
        expectedIntegrations.append("FramesTracking")
#endif // os(iOS) || os(tvOS)
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        expectedIntegrations.append("SessionReplay")
#endif
        #if SDK_V10
        expectedIntegrations.append("SwiftAsync")
        #endif
#if canImport(MetricKit) && !os(tvOS) && SDK_V10
        expectedIntegrations.append("MetricKit")
#endif

        let actual = try lastSentEvent()
        assertArrayEquals(
            expected: expectedIntegrations,
            actual: actual.sdk?["integrations"] as? [String]
        )
    }

    func testSetSDKFeatures() throws {
        let sut = fixture.getSut { options in
            options.enableCaptureFailedRequests = true
        }

        sut.capture(message: "message")

        let actual = try lastSentEvent()
        let features = try XCTUnwrap(actual.sdk?["features"] as? [String])
        XCTAssertTrue(features.contains("captureFailedRequests"))
    }

    func testFileManagerCantBeInit() throws {
        try SentryFileManager.prepareInitError()
        defer {
            // We can not directly throw in a defer-block, so we catch the error and fail the test manually
            do {
                try SentryFileManager.tearDownInitError()
            } catch {
                XCTFail("Failed to tear down SentryFileManager error: \(error)")
            }
        }

        let options = Options()
        options.dsn = SentryClientTests.dsn
        let client = SentryClientInternal(options: options)

        XCTAssertNil(client)
    }

    func testInstallationIdSetWhenNoUserId() throws {
        fixture.getSut().capture(message: "any message")

        let actual = try lastSentEvent()
        let options = SentrySDK.internal.options
        XCTAssertEqual(SentryInstallation.id(withCacheDirectoryPath: options.cacheDirectoryPath), actual.user?.userId)
    }

    func testInstallationIdNotSetWhenDataCollectionUserInfoDisabled() throws {
#if !SDK_V10
        throw XCTSkip("Test skipped for SDK_V10")
#else
        fixture.getSut(configureOptions: { options in
            options.dataCollection.userInfo = false
        }).capture(message: "any message")

        let actual = try lastSentEvent()
        XCTAssertNil(actual.user)
#endif
    }

    func testExplicitUserIsSetWhenDataCollectionUserInfoDisabled() throws {
#if !SDK_V10
        throw XCTSkip("Test skipped for SDK_V10")
#else
        let scope = Scope()
        let user = User()
        user.email = "jane@example.com"
        scope.setUser(user)

        fixture.getSut(configureOptions: { options in
            options.dataCollection.userInfo = false
        }).capture(message: "any message", scope: scope)

        let actual = try lastSentEvent()
        XCTAssertEqual(actual.user?.email, "jane@example.com")
#endif
    }

    func testCapture_whenRequestHeadersAreExplicitAndCollectionIsOff_shouldNotFilterHeaders() throws {
#if !SDK_V10
        throw XCTSkip("Test skipped for SDK_V10")
#else
        // -- Arrange --
        let event = Event()
        let request = SentryRequest()
        request.headers = ["Authorization": "Bearer user-provided-token"]
        event.request = request
        let sut = fixture.getSut { options in
            options.dataCollection.httpHeaders = .init(request: .off, response: .off)
        }

        // -- Act --
        sut.capture(event: event)

        // -- Assert --
        let capturedEvent = try lastSentEvent()
        XCTAssertEqual(capturedEvent.request?.headers, [
            "Authorization": "Bearer user-provided-token"
        ])
#endif // SDK_V10
    }

#if !SDK_V10
    func testInstallationIdNotSetWhenUserIsSetWithoutId() throws {
        let scope = fixture.scope
        scope.setUser(fixture.user)
        fixture.getSut().capture(message: "any message", scope: scope)

        let actual = try lastSentEventWithAttachment()
        XCTAssertEqual(fixture.user.userId, actual.user?.userId)
        XCTAssertEqual(fixture.user.email, actual.user?.email)
    }
#endif // !SDK_V10

#if SDK_V10
    func testCapture_whenUserHasNoId_shouldApplyInstallationIdFallback() throws {
        // -- Arrange --
        let scope = fixture.scope
        let user = fixture.user
        user.username = "jane"
        scope.setUser(user)
        let sut = fixture.getSut()

        // -- Act --
        sut.capture(message: "any message", scope: scope)

        // -- Assert --
        let actual = try lastSentEventWithAttachment()
        XCTAssertEqual(SentryInstallation.id(withCacheDirectoryPath: sut.options.cacheDirectoryPath), actual.user?.userId)
        XCTAssertEqual(actual.user?.email, user.email)
        XCTAssertEqual(actual.user?.username, "jane")
        XCTAssertNil(user.userId)
    }

    func testCapture_whenEventUserHasEmptyId_shouldApplyInstallationIdFallback() throws {
        // -- Arrange --
        let event = Event()
        let user = User()
        user.userId = ""
        user.username = "jane"
        event.user = user
        let sut = fixture.getSut()

        // -- Act --
        sut.capture(event: event)

        // -- Assert --
        let actual = try lastSentEvent()
        XCTAssertEqual(SentryInstallation.id(withCacheDirectoryPath: sut.options.cacheDirectoryPath), actual.user?.userId)
        XCTAssertEqual(actual.user?.username, "jane")
    }

    func testCapture_whenUserInfoCollectionIsDisabled_shouldNotApplyInstallationIdFallback() throws {
        // -- Arrange --
        let scope = Scope()
        let user = User()
        user.username = "jane"
        scope.setUser(user)
        let sut = fixture.getSut { options in
            options.dataCollection.userInfo = false
        }

        // -- Act --
        sut.capture(message: "any message", scope: scope)

        // -- Assert --
        let actual = try lastSentEvent()
        XCTAssertNil(actual.user?.userId)
        XCTAssertEqual(actual.user?.username, "jane")
    }
#endif // SDK_V10

    func testInstallationIdNotSetWhenUserIsSetWithId() throws {
        let scope = Scope()
        let user = fixture.user
        user.userId = "id"
        scope.setUser(user)
        fixture.getSut().capture(message: "any message", scope: scope)

        let actual = try lastSentEvent()
        XCTAssertEqual(user.userId, actual.user?.userId)
        XCTAssertEqual(fixture.user.email, actual.user?.email)
    }

    func testSendDefaultPiiEnabled_GivenNoIP_sdkIPIsAuto() throws {
#if SDK_V10
        throw XCTSkip("Test skipped for SDK_V10")
#else
        fixture.getSut(configureOptions: { options in
            options.sendDefaultPii = true
        }).capture(message: "any")

        let actual = try lastSentEvent()
        XCTAssertNotNil(actual.sdk)
        let sdk = try XCTUnwrap(actual.sdk)
        XCTAssertNotNil(sdk["settings"])
        let settings = try XCTUnwrap(sdk["settings"] as? [String: Any])
        XCTAssertEqual(settings["infer_ip"] as? String, "auto")
#endif
    }

    func testDataCollectionUserInfoEnabledByDefault_GivenNoIP_sdkIPIsAuto() throws {
#if !SDK_V10
        throw XCTSkip("Test skipped for SDK_V10")
#else
        fixture.getSut().capture(message: "any")

        let actual = try lastSentEvent()
        let sdk = try XCTUnwrap(actual.sdk)
        let settings = try XCTUnwrap(sdk["settings"] as? [String: Any])
        XCTAssertEqual(settings["infer_ip"] as? String, "auto")
#endif
    }

    func testDataCollectionUserInfoDisabled_GivenNoIP_sdkIPIsNever() throws {
#if !SDK_V10
        throw XCTSkip("Test skipped for SDK_V10")
#else
        fixture.getSut(configureOptions: { options in
            options.dataCollection.userInfo = false
        }).capture(message: "any")

        let actual = try lastSentEvent()
        let sdk = try XCTUnwrap(actual.sdk)
        let settings = try XCTUnwrap(sdk["settings"] as? [String: Any])
        XCTAssertEqual(settings["infer_ip"] as? String, "never")
#endif
    }

    func testSendDefaultPiiEnabled_GivenIP_IPAddressNotChanged() throws {
#if SDK_V10
        throw XCTSkip("Test skipped for SDK_V10")
#else
        let scope = Scope()
        scope.setUser(fixture.user)

        fixture.getSut(configureOptions: { options in
            options.sendDefaultPii = true
        }).capture(message: "any", scope: scope)

        let actual = try lastSentEvent()
        XCTAssertEqual(fixture.user.ipAddress, actual.user?.ipAddress)
#endif
    }

    func testSendDefaultPiiDisabled_GivenIP_IPAddressNotChanged() throws {
        let scope = Scope()
        scope.setUser(fixture.user)

        fixture.getSut().capture(message: "any", scope: scope)

        let actual = try lastSentEvent()
        XCTAssertEqual(fixture.user.ipAddress, actual.user?.ipAddress)
    }

    func testStoreEnvelope_StoresEnvelopeToDisk() {
        fixture.getSut().store(SentryEnvelope(event: Event()))
        XCTAssertEqual(1, fixture.fileManager.getAllEnvelopes().count)
    }

    #if !SDK_V10
    @available(*, deprecated, message: "Testing deprecated onCrashedLastRun API")
    func testOnCrashedLastRun_OnCaptureCrashWithSession() {
        let event = TestData.event

        var onCrashedLastRunCalled = false
        fixture.getSut(configureOptions: { options in
            options.onCrashedLastRun = { _ in
                onCrashedLastRunCalled = true
            }
        }).captureFatalEvent(event, with: fixture.session, with: fixture.scope)

        XCTAssertTrue(onCrashedLastRunCalled)
    }

    @available(*, deprecated, message: "Testing deprecated onCrashedLastRun API")
    func testOnCrashedLastRun_DontRunIfBeforeSendReturnsNill() {
        let event = TestData.event

        var onCrashedLastRunCalled = false
        fixture.getSut(configureOptions: { options in
            options.beforeSend = { _ in
                return nil
            }
            options.onCrashedLastRun = { _ in
                onCrashedLastRunCalled = true
            }
        }).captureFatalEvent(event, with: fixture.session, with: fixture.scope)

        XCTAssertFalse(onCrashedLastRunCalled)
    }

    @available(*, deprecated, message: "Testing deprecated onCrashedLastRun API")
    func testOnCrashedLastRun_WithTwoCrashes_OnlyInvokeCallbackOnce() {
        let event = TestData.event

        var onCrashedLastRunCalled = false
        let client = fixture.getSut(configureOptions: { options in
            options.onCrashedLastRun = { crashEvent in
                onCrashedLastRunCalled = true
                XCTAssertEqual(event.eventId, crashEvent.eventId)
            }
        })

        client.captureFatalEvent(event, with: fixture.scope)
        client.captureFatalEvent(TestData.event, with: fixture.scope)

        XCTAssertTrue(onCrashedLastRunCalled)
    }
    #endif

    func testOnCrashedLastRun_WithoutCallback_DoesNothing() {
        let client = fixture.getSut()
        client.captureFatalEvent(TestData.event, with: fixture.scope)
    }

    #if !SDK_V10
    @available(*, deprecated, message: "Testing deprecated onCrashedLastRun API")
    func testOnCrashedLastRun_CallingCaptureCrash_OnlyInvokeCallbackOnce() {
        let event = TestData.event
        let callbackExpectation = expectation(description: "onCrashedLastRun called")

        var captureCrash: (() -> Void)?

        let client = fixture.getSut(configureOptions: { options in
            options.onCrashedLastRun = { crashEvent in
                callbackExpectation.fulfill()
                XCTAssertEqual(event.eventId, crashEvent.eventId)
                captureCrash?()
            }
        })
        captureCrash = { client.captureFatalEvent(event, with: self.fixture.scope) }

        client.captureFatalEvent(event, with: fixture.scope)

        wait(for: [callbackExpectation], timeout: 0.1)
    }
    #endif

    // MARK: - onLastRunStatusDetermined

    func testOnLastRunStatus_whenCaptureCrashWithSession_shouldCallWithDidCrash() {
        // -- Arrange --
        let event = TestData.event
        var receivedStatus: SentryLastRunStatus?
        var receivedEvent: Event?

        let client = fixture.getSut(configureOptions: { options in
            options.onLastRunStatusDetermined = { status, crashEvent in
                receivedStatus = status
                receivedEvent = crashEvent
            }
        })

        // -- Act --
        client.captureFatalEvent(event, with: fixture.session, with: fixture.scope)

        // -- Assert --
        XCTAssertEqual(receivedStatus, .didCrash)
        XCTAssertEqual(receivedEvent?.eventId, event.eventId)
    }

    func testOnLastRunStatus_whenBeforeSendReturnsNil_shouldNotCallCallback() {
        // -- Arrange --
        var callbackCalled = false

        fixture.getSut(configureOptions: { options in
            options.beforeSend = { _ in return nil }
            options.onLastRunStatusDetermined = { _, _ in
                callbackCalled = true
            }
        }).captureFatalEvent(TestData.event, with: fixture.session, with: fixture.scope)

        // -- Assert --
        XCTAssertFalse(callbackCalled)
    }

    func testOnLastRunStatus_whenTwoCrashes_shouldOnlyInvokeCallbackOnce() {
        // -- Arrange --
        let event = TestData.event
        var callCount = 0

        let client = fixture.getSut(configureOptions: { options in
            options.onLastRunStatusDetermined = { status, crashEvent in
                callCount += 1
                XCTAssertEqual(status, .didCrash)
                XCTAssertEqual(crashEvent?.eventId, event.eventId)
            }
        })

        // -- Act --
        client.captureFatalEvent(event, with: fixture.scope)
        client.captureFatalEvent(TestData.event, with: fixture.scope)

        // -- Assert --
        XCTAssertEqual(callCount, 1)
    }

    func testOnLastRunStatus_whenNoCallbackSet_shouldNotCrash() {
        // -- Arrange --
        let client = fixture.getSut()

        // -- Act & Assert -- (should not crash)
        client.captureFatalEvent(TestData.event, with: fixture.scope)
    }

    #if !SDK_V10
    @available(*, deprecated, message: "Testing deprecated onCrashedLastRun alongside onLastRunStatusDetermined")
    func testOnLastRunStatus_whenBothCallbacksSet_shouldCallBoth() {
        // -- Arrange --
        let event = TestData.event
        var onCrashedLastRunCalled = false
        var onLastRunStatusDeterminedCalled = false

        let client = fixture.getSut(configureOptions: { options in
            options.onCrashedLastRun = { _ in
                onCrashedLastRunCalled = true
            }
            options.onLastRunStatusDetermined = { status, _ in
                onLastRunStatusDeterminedCalled = true
                XCTAssertEqual(status, .didCrash)
            }
        })

        // -- Act --
        client.captureFatalEvent(event, with: fixture.session, with: fixture.scope)

        // -- Assert --
        XCTAssertTrue(onCrashedLastRunCalled)
        XCTAssertTrue(onLastRunStatusDeterminedCalled)
    }
    #endif

    func testSaveCrashTransaction_StoresEventWithTraceContext() throws {
        let transaction = fixture.transaction
        let client = fixture.getSut()
        client.saveCrashTransaction(transaction: transaction, scope: fixture.scope)

        XCTAssertEqual(fixture.transportAdapter.storeEventInvocations.first?.traceContext?.traceId, transaction.trace.traceId)
    }

    func testSaveCrashTransaction_StoresEventWithScope() throws {
        let transaction = fixture.transaction
        let client = fixture.getSut()
        client.saveCrashTransaction(transaction: transaction, scope: fixture.scope)

        let savedEvent = try XCTUnwrap(fixture.transportAdapter.storeEventInvocations.first?.event)

        XCTAssertEqual(["key": "value"], savedEvent.tags)
    }

    func testSaveCrashTransaction_whenScopeHasAttachments_shouldReceiveThemInBeforeSendTransactionHint() throws {
#if !SDK_V10
        throw XCTSkip("Test skipped for non SDK_V10")
#else
        // -- Arrange --
        let scopeAttachment = Attachment(data: Data("scope-data".utf8), filename: "scope.txt")
        let scope = Scope()
        scope.addAttachment(scopeAttachment)
        var receivedAttachments: [Attachment]?
        let sut = fixture.getSut(configureOptions: { options in
            options.beforeSendTransaction = { transaction, hint in
                receivedAttachments = hint.attachments
                return transaction
            }
        })

        // -- Act --
        sut.saveCrashTransaction(transaction: fixture.transaction, scope: scope)

        // -- Assert --
        XCTAssertEqual(try XCTUnwrap(receivedAttachments), [scopeAttachment])
        XCTAssertEqual(fixture.transportAdapter.storeEventInvocations.count, 1)
#endif // !SDK_V10
    }

    func testSaveCrashTransaction_DisabledClient_StoresNothing() throws {
        let transaction = fixture.transaction

        let client = fixture.getSutDisabledSdk()

        client.saveCrashTransaction(transaction: transaction, scope: fixture.scope)

        XCTAssertEqual(0, fixture.transportAdapter.storeEventInvocations.count)
    }

    func testCaptureTransactionEvent_sendTraceState() {
        let transaction = fixture.transaction
        let client = fixture.getSut()
        client.capture(event: transaction)

        XCTAssertNotNil(fixture.transportAdapter.sendEventWithTraceStateInvocations.first?.traceContext)
        XCTAssertEqual(fixture.transportAdapter.sendEventWithTraceStateInvocations.first?.traceContext?.traceId, transaction.trace.traceId)
    }

    func testCaptureEvent_sendTraceState() {
        let event = Event(level: SentryLevel.warning)
        event.message = fixture.message
        let scope = Scope()
        scope.span = fixture.trace

        let client = fixture.getSut()
        client.capture(event: event, scope: scope)

        XCTAssertNotNil(fixture.transportAdapter.sendEventWithTraceStateInvocations.first?.traceContext)
        XCTAssertEqual(fixture.transportAdapter.sendEventWithTraceStateInvocations.first?.traceContext?.traceId, fixture.trace.traceId)
    }

    func test_AddCrashReportAttacment_withViewHierarchy() throws {
        let scope = Scope()

        let tempFile = FileManager.default.temporaryDirectory.appendingPathComponent("view-hierarchy.json")
        try Data("data".utf8).write(to: tempFile)

        scope.addCrashReportAttachment(inPath: tempFile.path)

        XCTAssertEqual(scope.attachments.count, 0)
        XCTAssertEqual(scope.crashReportAttachments.count, 1)
        let attachment = try XCTUnwrap(scope.crashReportAttachments.first)
        XCTAssertEqual(attachment.filename, "view-hierarchy.json")
        XCTAssertEqual(attachment.contentType, "application/json")
        XCTAssertEqual(attachment.attachmentType, .viewHierarchy)
    }

    func testCaptureEvent_withAdditionalEnvelopeItem() throws {
        let event = Event(level: SentryLevel.warning)
        event.message = fixture.message

        let attachment = "{}"
        let data = try XCTUnwrap(attachment.data(using: .utf8))
        let itemHeader = SentryEnvelopeItemHeader(type: "attachment", length: UInt(data.count))
        let item = SentryEnvelopeItem(header: itemHeader, data: data)

        let client = fixture.getSut()
        client.capture(event: event, scope: Scope(), additionalEnvelopeItems: [item])

        XCTAssertEqual(item, fixture.transportAdapter.sendEventWithTraceStateInvocations.first?.additionalEnvelopeItems.first)
    }

    func testConcurrentlyAddingInstalledIntegrations_WhileSendingEvents() {
        let sut = fixture.getSut()

        let hub = SentryHubInternal(client: sut, andScope: nil)
        SentrySDKInternal.setCurrentHub(hub)

        func addIntegrations(amount: Int) {
            let emptyIntegration = EmptyIntegration()
            for i in 0..<amount {
                hub.addInstalledIntegration(emptyIntegration, name: "Integration\(i)")
            }
        }

        // So that the loop in Client.setSDK overlaps with addingIntegrations
        addIntegrations(amount: 1_000)

        let queue = fixture.queue

        // Run this in a loop to ensure that add while iterating over the integrations
        // Running it once doesn't guaranty failure
        for i in 0..<10 {
            let expectation = XCTestExpectation(description: "Add integrations completed \(i)")
            queue.async {
                addIntegrations(amount: 1_000)
                expectation.fulfill()
            }

            sut.capture(event: Event())
            wait(for: [expectation], timeout: 10)
            hub.removeAllIntegrations()
        }
    }

    func testCaptureReplayEvent() throws {
        let sut = fixture.getSut()
        let replayEvent = SentryReplayEvent(eventId: SentryId(), replayStartTimestamp: Date(), replayType: .session, segmentId: 2)
        let replayRecording = SentryReplayRecording(segmentId: 2, size: 200, start: Date(timeIntervalSince1970: 2), duration: 5_000, frameCount: 5, frameRate: 1, height: 930, width: 390, extraEvents: [])

        //Not a video url, but its ok for test the envelope
        let movieUrl = try XCTUnwrap(sentryTestResourceBundle(for: self.classForCoder).url(forResource: "Fixtures/raw", withExtension: "json"))

        sut.capture(replayEvent, replayRecording: replayRecording, video: movieUrl, with: Scope())
        let envelope = fixture.transport.sentEnvelopes.first
        XCTAssertEqual(try XCTUnwrap(envelope?.items.first).header.type, SentryEnvelopeItemTypes.replayVideo)
    }

    func testCaptureReplayEvent_WrongEventFromEventProcessor() throws {
        let sut = fixture.getSut()
        sut.options.beforeSend = { _ in
            return Event()
        }

        let replayEvent = SentryReplayEvent(eventId: SentryId(), replayStartTimestamp: Date(), replayType: .session, segmentId: 2)
        let replayRecording = SentryReplayRecording(segmentId: 3, size: 200, start: Date(timeIntervalSince1970: 2), duration: 5_000, frameCount: 5, frameRate: 1, height: 930, width: 390, extraEvents: [])

        let movieUrl = try XCTUnwrap(sentryTestResourceBundle(for: self.classForCoder).url(forResource: "Fixtures/raw", withExtension: "json"))
        sut.capture(replayEvent, replayRecording: replayRecording, video: movieUrl, with: Scope())

        //Nothing should be captured because beforeSend returned a non ReplayEvent
        XCTAssertEqual(self.fixture.transport.sentEnvelopes.count, 0)
    }

    func testCaptureReplayEvent_DontCaptureNilEvent() throws {
        let sut = fixture.getSut()
        sut.options.beforeSend = { _ in
            return nil
        }

        let replayEvent = SentryReplayEvent(eventId: SentryId(), replayStartTimestamp: Date(), replayType: .session, segmentId: 2)
        let replayRecording = SentryReplayRecording(segmentId: 3, size: 200, start: Date(timeIntervalSince1970: 2), duration: 5_000, frameCount: 5, frameRate: 1, height: 930, width: 390, extraEvents: [])

        let movieUrl = try XCTUnwrap(sentryTestResourceBundle(for: self.classForCoder).url(forResource: "Fixtures/raw", withExtension: "json"))
        sut.capture(replayEvent, replayRecording: replayRecording, video: movieUrl, with: Scope())

        //Nothing should be captured because beforeSend returned nil
        XCTAssertEqual(self.fixture.transport.sentEnvelopes.count, 0)
    }

    func testCaptureReplayEvent_InvalidFile() throws {
        let sut = fixture.getSut()
        sut.options.beforeSend = { _ in
            return nil
        }

        let replayEvent = SentryReplayEvent(eventId: SentryId(), replayStartTimestamp: Date(), replayType: .session, segmentId: 2)
        let replayRecording = SentryReplayRecording(segmentId: 3, size: 200, start: Date(timeIntervalSince1970: 2), duration: 5_000, frameCount: 5, frameRate: 1, height: 930, width: 390, extraEvents: [])

        let movieUrl = try XCTUnwrap(URL(string: "NoFile"))
        sut.capture(replayEvent, replayRecording: replayRecording, video: movieUrl, with: Scope())

        //Nothing should be captured because beforeSend returned nil
        XCTAssertEqual(self.fixture.transport.sentEnvelopes.count, 0)
    }

    func testCaptureReplayEvent_noBradcrumbsThreadsDebugMeta() throws {
        let sut = fixture.getSut()
        let replayEvent = SentryReplayEvent(eventId: SentryId(), replayStartTimestamp: Date(), replayType: .session, segmentId: 2)
        let replayRecording = SentryReplayRecording(segmentId: 2, size: 200, start: Date(timeIntervalSince1970: 2), duration: 5_000, frameCount: 5, frameRate: 1, height: 930, width: 390, extraEvents: [])

        //Not a video url, but its ok for test the envelope
        let movieUrl = try XCTUnwrap(sentryTestResourceBundle(for: self.classForCoder).url(forResource: "Fixtures/raw", withExtension: "json"))

        let scope = Scope()
        scope.addBreadcrumb(Breadcrumb(level: .debug, category: "Test Breadcrumb"))

        sut.capture(replayEvent, replayRecording: replayRecording, video: movieUrl, with: scope)

        XCTAssertNil(replayEvent.breadcrumbs)
        XCTAssertNil(replayEvent.threads)
        XCTAssertNil(replayEvent.debugMeta)
    }

    func testCaptureReplayEvent_overrideEnvelopeHeaderSDKInfo() throws {
        let sut = fixture.getSut()
        let replayEvent = SentryReplayEvent(eventId: SentryId(), replayStartTimestamp: Date(), replayType: .session, segmentId: 2)
        replayEvent.sdk = ["name": "Test SDK", "version": "1.0.0"]
        let replayRecording = SentryReplayRecording(segmentId: 2, size: 200, start: Date(timeIntervalSince1970: 2), duration: 5_000, frameCount: 5, frameRate: 1, height: 930, width: 390, extraEvents: [])

        //Not a video url, but its ok for test the envelope
        let movieUrl = try XCTUnwrap(sentryTestResourceBundle(for: self.classForCoder).url(forResource: "Fixtures/raw", withExtension: "json"))

        let scope = Scope()
        scope.addBreadcrumb(Breadcrumb(level: .debug, category: "Test Breadcrumb"))

        sut.capture(replayEvent, replayRecording: replayRecording, video: movieUrl, with: scope)

        let header = try XCTUnwrap(self.fixture.transport.sentEnvelopes.first?.header)

        XCTAssertEqual(header.sdkInfo?.name, "Test SDK")
        XCTAssertEqual(header.sdkInfo?.version, "1.0.0")
    }

    func testCaptureReplayEvent_preparingEventFails_shouldNotCaptureAndRecordLostEvent() throws {
        // -- Arrange --
        let sut = fixture.getSut()
        let replayEvent = SentryReplayEvent(eventId: SentryId(), replayStartTimestamp: Date(), replayType: .session, segmentId: 2)
        replayEvent.sdk = ["name": "Test SDK", "version": "1.0.0"]
        let replayRecording = SentryReplayRecording(
            segmentId: 2,
            size: 200,
            start: Date(timeIntervalSince1970: 2),
            duration: 5_000,
            frameCount: 5,
            frameRate: 1,
            height: 930,
            width: 390,
            extraEvents: [
                SentryRRWebEvent(
                    type: .custom,
                    timestamp: Date(timeIntervalSince1970: 0),
                    data: ["KEY": NSObject()] // There is a non-serializable object in the extra events, which will cause the event preparation to fail
                )
            ]
        )
        let movieUrl = try XCTUnwrap(URL(string: "https://example.com/movie.mp4"))
        let scope = Scope()

        // -- Act --
        sut.capture(replayEvent, replayRecording: replayRecording, video: movieUrl, with: scope)

        // -- Assert --
        XCTAssertEqual(fixture.transport.sentEnvelopes.count, 0)

        XCTAssertEqual(fixture.transport.recordLostEventsWithCount.count, 1)
        let lostEvent = try XCTUnwrap(fixture.transport.recordLostEventsWithCount.first)
        XCTAssertEqual(lostEvent.category, .replay)
        XCTAssertEqual(lostEvent.reason, SentryDiscardReason.insufficientData)
        XCTAssertEqual(lostEvent.quantity, 1)
    }

    func testCaptureFatalEventSetReplayInScope() {
        let sut = fixture.getSut()
        let event = Event()
        event.isFatalEvent = true
        let scope = Scope()
        event.context = ["replay": ["replay_id": "someReplay"]]
        sut.captureFatalEvent(event, with: SentrySession(releaseName: "", distinctId: ""), with: scope)
        XCTAssertEqual(scope.replayId, "someReplay")
    }

    func testCaptureLog() throws {
        let sut = fixture.getSut()

        // Create a test log buffer to verify addLog is called
        let testProcessor = TestTelemetryProcessorForClient()
        Dynamic(sut).telemetryProcessor = testProcessor

        let log = SentryLog(
            timestamp: Date(timeIntervalSince1970: 1_627_846_801),
            traceId: SentryId.empty, // Temporary set to empty until its assigned by the buffer.
            level: .info,
            body: "Test log message",
            attributes: [:]
        )
        let scope = Scope()

        sut._swiftCaptureLog(log, with: scope)

        // Verify that the log was passed to the log buffer
        XCTAssertEqual(testProcessor.addLogInvocations.count, 1)
        XCTAssertEqual(testProcessor.addLogInvocations.first?.body, "Test log message")
        XCTAssertEqual(testProcessor.addLogInvocations.first?.level, .info)
    }

    func testCaptureLog_appliesScopeToLog() throws {
        // -- Arrange --
        let sut = fixture.getSut()

        let testProcessor = TestTelemetryProcessorForClient()
        Dynamic(sut).telemetryProcessor = testProcessor

        let log = SentryLog(
            timestamp: Date(timeIntervalSince1970: 1_627_846_801),
            traceId: SentryId.empty,
            level: .info,
            body: "Test log message",
            attributes: [:]
        )
        let scope = Scope()

        // -- Act --
        sut._swiftCaptureLog(log, with: scope)

        // -- Assert --
        XCTAssertEqual(testProcessor.addLogInvocations.count, 1)
        let enrichedLog = try XCTUnwrap(testProcessor.addLogInvocations.first)

        XCTAssertEqual(enrichedLog.attributes["sentry.sdk.name"]?.value as? String, SentryMeta.sdkName)
        XCTAssertEqual(enrichedLog.attributes["sentry.sdk.version"]?.value as? String, SentryMeta.versionString)
        XCTAssertEqual(enrichedLog.attributes["sentry.environment"]?.value as? String, sut.options.environment)
    }

    // MARK: - BeforeSendLog Callback Tests

    func testCaptureLog_beforeSendLogModifiesLog() throws {
        // -- Arrange --
        let sut = fixture.getSut()

        var beforeSendCalled = false
        sut.options.beforeSendLog = { log in
            beforeSendCalled = true

            XCTAssertEqual(log.level, .info)
            XCTAssertEqual(log.body, "Original message")

            log.body = "Modified by callback"
            log.level = .warn
            log.setAttribute(SentryLog.Attribute(boolean: true), forKey: "callback_modified")

            return log
        }

        let testProcessor = TestTelemetryProcessorForClient()
        Dynamic(sut).telemetryProcessor = testProcessor

        let log = SentryLog(level: .info, body: "Original message")
        let scope = Scope()

        // -- Act --
        sut._swiftCaptureLog(log, with: scope)

        // -- Assert --
        XCTAssertTrue(beforeSendCalled)
        XCTAssertEqual(testProcessor.addLogInvocations.count, 1)

        let capturedLog = try XCTUnwrap(testProcessor.addLogInvocations.first)
        XCTAssertEqual(capturedLog.level, .warn)
        XCTAssertEqual(capturedLog.body, "Modified by callback")
        XCTAssertEqual(capturedLog.attributes["callback_modified"]?.value as? Bool, true)
    }

    func testCaptureLog_beforeSendLogReturnsDifferentInstance_ProcessedLogIsSent() throws {
        // -- Arrange --
        let sut = fixture.getSut()

        // Return a brand-new instance instead of mutating the input, so this catches a missing
        // reassignment of the processed log before it's forwarded to the telemetry processor.
        let replacement = SentryLog(level: .warn, body: "Replaced by callback")
        sut.options.beforeSendLog = { _ in replacement }

        let testProcessor = TestTelemetryProcessorForClient()
        Dynamic(sut).telemetryProcessor = testProcessor

        let log = SentryLog(level: .info, body: "Original message")

        // -- Act --
        sut._swiftCaptureLog(log, with: Scope())

        // -- Assert --
        XCTAssertEqual(testProcessor.addLogInvocations.count, 1)
        let capturedLog = try XCTUnwrap(testProcessor.addLogInvocations.first)
        XCTAssertIdentical(capturedLog, replacement)
    }

    func testCaptureLog_beforeSendLogReturnsNil_logDropped() throws {
        // -- Arrange --
        let sut = fixture.getSut()

        var beforeSendCalled = false
        var droppedLog: SentryLog?
        sut.options.beforeSendLog = { log in
            beforeSendCalled = true
            droppedLog = log
            return nil // Drop the log
        }

        let testProcessor = TestTelemetryProcessorForClient()
        Dynamic(sut).telemetryProcessor = testProcessor

        let log = SentryLog(level: .info, body: "This log should be dropped")
        let scope = Scope()

        let dispatchAsyncCallsBefore = fixture.dispatchQueue.dispatchAsyncCalled

        // -- Act --
        sut._swiftCaptureLog(log, with: scope)

        // -- Assert --
        XCTAssertTrue(beforeSendCalled)
        XCTAssertEqual(testProcessor.addLogInvocations.count, 0, "Log should be dropped when beforeSendLog returns nil")

        // The recording must be offloaded to the dispatch queue, not run on the calling thread.
        XCTAssertEqual(fixture.dispatchQueue.dispatchAsyncCalled, dispatchAsyncCallsBefore + 1)

        // A dropped log records both a log_item outcome (count 1) and a log_byte outcome with the
        // dropped log's serialized byte size. The dispatched block runs synchronously in tests.
        let lostItem = try XCTUnwrap(fixture.transport.recordLostEvents.first)
        XCTAssertEqual(lostItem.category, .logItem)
        XCTAssertEqual(lostItem.reason, .beforeSend)

        let lostByte = try XCTUnwrap(fixture.transport.recordLostEventsWithCount.first)
        XCTAssertEqual(lostByte.category, .logByte)
        XCTAssertEqual(lostByte.reason, .beforeSend)
        XCTAssertEqual(lostByte.quantity, SentryLogClientReport.serializedByteCount(for: try XCTUnwrap(droppedLog)))
    }

    func testCaptureLog_beforeSendLogNotSet_logCapturedUnmodified() throws {
        // -- Arrange --
        let sut = fixture.getSut()
        sut.options.beforeSendLog = nil

        let testProcessor = TestTelemetryProcessorForClient()
        Dynamic(sut).telemetryProcessor = testProcessor

        let log = SentryLog(level: .debug, body: "Debug message")
        let scope = Scope()

        // -- Act --
        sut._swiftCaptureLog(log, with: scope)

        // -- Assert --
        XCTAssertEqual(testProcessor.addLogInvocations.count, 1)

        let capturedLog = try XCTUnwrap(testProcessor.addLogInvocations.first)
        XCTAssertEqual(capturedLog.level, .debug)
        XCTAssertEqual(capturedLog.body, "Debug message")
    }

    func testCaptureLog_beforeSendLogCalledAfterScopeIsApplied() throws {
        // -- Arrange --
        let sut = fixture.getSut()

        var beforeSendCalled = false
        sut.options.beforeSendLog = { log in
            beforeSendCalled = true

            // Verify that scope attributes were already applied before the callback runs
            XCTAssertEqual(log.attributes["sentry.sdk.name"]?.value as? String, SentryMeta.sdkName,
                          "Scope should be applied BEFORE beforeSendLog callback")
            XCTAssertEqual(log.attributes["sentry.environment"]?.value as? String, sut.options.environment,
                          "Scope should be applied BEFORE beforeSendLog callback")

            return log
        }

        let testProcessor = TestTelemetryProcessorForClient()
        Dynamic(sut).telemetryProcessor = testProcessor

        let log = SentryLog(level: .info, body: "Test message")
        let scope = Scope()

        // -- Act --
        sut._swiftCaptureLog(log, with: scope)

        // -- Assert --
        XCTAssertTrue(beforeSendCalled, "beforeSendLog should be called")
        XCTAssertEqual(testProcessor.addLogInvocations.count, 1)
    }

    func testFlushCallsLogBufferCaptureLogs() {
        let sut = fixture.getSut()

        let testProcessor = TestTelemetryProcessorForClient()
        Dynamic(sut).telemetryProcessor = testProcessor

        XCTAssertEqual(testProcessor.forwardTelemetryDataInvocations.count, 0)

        sut.flush(timeout: 1.0)

        XCTAssertEqual(testProcessor.forwardTelemetryDataInvocations.count, 1)
    }

    #if !SDK_V10
    func testCaptureLog_withLogsDisabled_logStillCaptured() {
        // -- Arrange --
        // enableLogs is a legacy compatibility option and must not gate manual log APIs.
        let sut = fixture.getSut()
        sut.options.enableLogs = false

        let testProcessor = TestTelemetryProcessorForClient()
        Dynamic(sut).telemetryProcessor = testProcessor

        let log = SentryLog(level: .info, body: "This log should still be captured")
        let scope = Scope()

        // -- Act --
        sut._swiftCaptureLog(log, with: scope)

        // -- Assert --
        XCTAssertEqual(testProcessor.addLogInvocations.count, 1, "Manual logs must not be gated by enableLogs")
        XCTAssertEqual(testProcessor.addLogInvocations.first?.body, "This log should still be captured")
    }
    #endif // !SDK_V10

    func testCaptureLog_whenClientDisabled_logDropped() {
        // The full isDisabled logic is covered elsewhere; this just verifies _swiftCaptureLog
        // consults it. We use the no-DSN case as a representative disabled state.
        // -- Arrange --
        let sut = fixture.getSutWithNoDsn()

        let testProcessor = TestTelemetryProcessorForClient()
        Dynamic(sut).telemetryProcessor = testProcessor

        let log = SentryLog(level: .info, body: "This log should be dropped")
        let scope = Scope()

        // -- Act --
        sut._swiftCaptureLog(log, with: scope)

        // -- Assert --
        XCTAssertEqual(testProcessor.addLogInvocations.count, 0, "Log should be dropped when the client is disabled")
    }

}

extension SentryClientTests {

    final class SentryTestSessionDelegate: SentryTestSessionDelegateWrapper {
        private let handler: () -> SentrySession?

        init(handler: @escaping () -> SentrySession?) {
            self.handler = handler
        }

        override func wrapper_incrementSessionErrors() -> Any? {
            handler()
        }
    }

    private func givenEventWithDebugMeta() -> Event {
        let event = Event(level: SentryLevel.fatal)
        let debugMeta = DebugMeta()
        debugMeta.codeFile = "Me"
        let debugMetas = [debugMeta]
        event.debugMeta = debugMetas
        return event
    }

    private func givenEventWithThreads() -> Event {
        let event = Event(level: SentryLevel.fatal)
        let thread = SentryThread(threadId: 1)
        thread.crashed = true
        let threads = [thread]
        event.threads = threads
        return event
    }

    private func getSpan(operation: String, tracer: SentryTracer) -> Span {
#if os(iOS) || os(tvOS) || os(visionOS)
        return SentrySpanInternal(tracer: tracer, context: SpanContext(operation: operation), framesTracker: nil)
#else
        return  SentrySpanInternal(tracer: tracer, context: SpanContext(operation: operation))
        #endif
    }

    private func beforeSendReturnsNil(capture: (SentryClientInternal) -> Void) {
        capture(fixture.getSut(configureOptions: { options in
            options.beforeSend = { _ in
                nil
            }
        }))
    }

    private func beforeSendTransactionReturnsNil(capture: (SentryClientInternal) -> Void) {
        capture(fixture.getSut(configureOptions: { options in
            configureBeforeSendTransaction(options) { _ in nil }
        }))
    }

    private func configureBeforeSendTransaction(
        _ options: Options,
        callback: @escaping (Transaction) -> Transaction?
    ) {
#if SDK_V10
        options.beforeSendTransaction = { transaction, _ in callback(transaction) }
#else
        options.beforeSend = { event in
            guard let transaction = event as? Transaction else {
                return event
            }
            return callback(transaction)
        }
#endif // SDK_V10
    }

    private func assertNoEventSent() {
        XCTAssertEqual(0, fixture.transportAdapter.sendEventWithTraceStateInvocations.count, "No events should have been sent.")
    }

    private func assertEventNotSent(eventId: SentryId?) {
        let eventWasSent = fixture.transportAdapter.sendEventWithTraceStateInvocations.invocations.contains { eventArguments in
            eventArguments.event.eventId == eventId
        }
        XCTAssertFalse(eventWasSent)
    }

    private func lastSentEvent() throws -> Event {
        XCTAssertNotNil(fixture.transportAdapter.sendEventWithTraceStateInvocations.last)
        let lastSentEventArguments = try XCTUnwrap(fixture.transportAdapter.sendEventWithTraceStateInvocations.last)
        return lastSentEventArguments.event
    }

    private func lastSentEventWithAttachment() throws -> Event {
        XCTAssertNotNil(fixture.transportAdapter.sendEventWithTraceStateInvocations.last)
        let lastSentEventArguments = try XCTUnwrap(fixture.transportAdapter.sendEventWithTraceStateInvocations.last)
        XCTAssertEqual([TestData.dataAttachment], lastSentEventArguments.attachments)
        return lastSentEventArguments.event
    }

    private func assertFeatureFlags(on event: Event) throws {
        let flags = try XCTUnwrap(event.context?["flags"])
        let values = try XCTUnwrap(flags["values"] as? [[String: Any]])
        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(values.element(at: 0)?["flag"] as? String, "checkout")
        XCTAssertEqual(values.element(at: 0)?["result"] as? Bool, true)
    }

    private func assertValidErrorEvent(_ event: Event, _ expectedError: NSError, exceptionValue: String? = nil) throws {
        XCTAssertEqual(SentryLevel.error, event.level)
        XCTAssertEqual(expectedError, event.error as NSError?)

        guard let exceptions = event.exceptions else {
            XCTFail("Event should contain one exception"); return
        }
        XCTAssertEqual(1, exceptions.count)
        let exception = try XCTUnwrap(exceptions.first)
        XCTAssertEqual(expectedError.domain, exception.type)

        XCTAssertEqual(exceptionValue ?? "Code: \(expectedError.code)", exception.value)

        XCTAssertNil(exception.threadId)
        XCTAssertNil(exception.stacktrace)

        let mechanism = try XCTUnwrap(exception.mechanism)
        let meta = try XCTUnwrap(mechanism.meta)
        let actualError = try XCTUnwrap(meta.error)
        XCTAssertEqual("NSError", mechanism.type)
        XCTAssertEqual(expectedError.domain, Dynamic(actualError).domain.asString)
        XCTAssertEqual(expectedError.code, Dynamic(actualError).code.asInt)

        assertValidDebugMeta(actual: event.debugMeta, forThreads: event.threads)
        assertValidThreads(actual: event.threads)
    }

    private func assertValidExceptionEvent(_ event: Event) throws {
        XCTAssertEqual(SentryLevel.error, event.level)
        let firstException = try XCTUnwrap(XCTUnwrap(event.exceptions).first)
        XCTAssertEqual(exception.reason, firstException.value)
        XCTAssertEqual(exception.name.rawValue, firstException.type)
        assertValidDebugMeta(actual: event.debugMeta, forThreads: event.threads)
        assertValidThreads(actual: event.threads)
    }

    private func assertValidDebugMeta(actual: [DebugMeta]?, forThreads threads: [SentryThread]?) {
        let debugMetas = fixture.debugImageProvider.getDebugImagesFromCacheForThreads(threads: threads ?? [])

        XCTAssertEqual(debugMetas.count, actual?.count)
        XCTAssertEqual(debugMetas, actual ?? [])
    }

    private func assertValidThreads(actual: [SentryThread]?) {
        let expected = fixture.threadInspector.getCurrentThreads()
        XCTAssertEqual(expected.count, actual?.count)
        XCTAssertEqual(expected, actual)
    }

    private func shortenIntegrations(_ integrations: [String]?) -> [String]? {
        return integrations?.map { $0.replacingOccurrences(of: "Sentry", with: "").replacingOccurrences(of: "Integration", with: "") }
    }

    private func assertNothingSent() {
        XCTAssertTrue(fixture.transport.sentEnvelopes.isEmpty)
        XCTAssertEqual(0, fixture.transportAdapter.sentEventsWithSessionTraceState.count)
        XCTAssertEqual(0, fixture.transportAdapter.sendEventWithTraceStateInvocations.count)
    }

    private func assertLostEventRecorded(category: SentryDataCategory, reason: SentryDiscardReason) {
        XCTAssertEqual(1, fixture.transport.recordLostEvents.count)
        let lostEvent = fixture.transport.recordLostEvents.first
        XCTAssertEqual(category, lostEvent?.category)
        XCTAssertEqual(reason, lostEvent?.reason)
    }

    private func assertLostEventWithCountRecorded(category: SentryDataCategory, reason: SentryDiscardReason, quantity: UInt) {
        XCTAssertEqual(1, fixture.transport.recordLostEventsWithCount.count)
        let lostEvent = fixture.transport.recordLostEventsWithCount.first
        XCTAssertEqual(category, lostEvent?.category)
        XCTAssertEqual(reason, lostEvent?.reason)
        XCTAssertEqual(quantity, lostEvent?.quantity)
    }

    private enum TestError: Error {
        case invalidTest
        case testIsFailing
        case somethingElse
    }

    class TestAttachmentProcessor: NSObject, SentryClientAttachmentProcessor {

        var callback: (([Attachment], Event) -> [Attachment])

        init(callback: @escaping ([Attachment], Event) -> [Attachment]) {
            self.callback = callback
        }

        func processAttachments(_ attachments: [Attachment], for event: Event) -> [Attachment] {
            return callback(attachments, event)
        }
    }

    func assertSampleRate( sampleRate: NSNumber?, randomValue: Double, isSampled: Bool) throws {
        fixture.random.value = randomValue

        let eventId = fixture.getSut(configureOptions: { options in
            options.sampleRate = sampleRate
        }).capture(event: TestData.event)

        if isSampled {
            eventId.assertIsEmpty()
            assertNothingSent()
        } else {
            eventId.assertIsNotEmpty()
            let actual = try lastSentEvent()
            XCTAssertEqual(eventId, actual.eventId)
        }
    }

}

final class TestTelemetryProcessorForClient: SentryObjCTelemetryProcessor {
    var addLogInvocations = Invocations<SentryLog>()
    var forwardTelemetryDataInvocations = Invocations<Void>()

    func add(log: SentryLog) {
        addLogInvocations.record(log)
    }

    func forwardTelemetryData() -> TimeInterval {
        forwardTelemetryDataInvocations.record(())
        return 0.0
    }
}

enum SentryClientError: Error {
    case someError
    case invalidInput(String)
}

enum SentryClientErrorWithDebugDescription: Error {
    case someError
}

extension SentryClientErrorWithDebugDescription: CustomNSError {
    var errorUserInfo: [String: Any] {
        func getDebugDescription() -> String {
            switch self {
            case .someError:
                return  "anotherError"
            }
        }

        return [NSDebugDescriptionErrorKey: getDebugDescription()]
    }
}

#if os(iOS) || os(tvOS)
var active: () -> SentryApplication = {
    let application = TestSentryUIApplication()
    application.unsafeApplicationState = .active
    return { application }
}()

var background: () -> SentryApplication = {
    let application = TestSentryUIApplication()
    application.unsafeApplicationState = .background
    return { application }
}()

var inactive: () -> SentryApplication = {
    let application = TestSentryUIApplication()
    application.unsafeApplicationState = .inactive
    return { application }
}()
#endif

// swiftlint:enable file_length
