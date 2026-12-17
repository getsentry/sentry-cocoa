@_spi(Private) import SentryTestUtils
#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import _SentryPrivate
import XCTest

// swiftlint:disable file_length
class SentryHttpTransportTests: XCTestCase {

    private static let dsnAsString = TestConstants.dsnAsString(username: "SentryHttpTransportTests")

    private class Fixture {
        let event: Event
        let eventEnvelope: SentryEnvelope
        let attachmentEnvelopeItem: SentryEnvelopeItem
        let eventWithAttachmentRequest: URLRequest
        let eventWithSessionEnvelope: SentryEnvelope
        let eventWithSessionRequest: URLRequest
        let session: SentrySession
        let sessionEnvelope: SentryEnvelope
        let sessionRequest: URLRequest
        let currentDateProvider: TestCurrentDateProvider
        let fileManager: SentryFileManager
        let options: Options
        let requestManager: TestRequestManager
        let requestBuilder = TestNSURLRequestBuilder()
        let rateLimits: DefaultRateLimits
        let dispatchQueueWrapper: TestSentryDispatchQueueWrapper = {
            let dqw = TestSentryDispatchQueueWrapper()
            dqw.dispatchAfterExecutesBlock = true
            return dqw
        }()

        let reachability = TestSentryReachability()

        let flushTimeout: TimeInterval = 2.0

        let feedback: SentryFeedback = TestData.feedback
        
        let clientReport: SentryClientReport
        let clientReportEnvelope: SentryEnvelope
        let clientReportRequest: URLRequest

        // Real log envelope payload, encoded the same way the SDK batches logs. We assert the
        // recorded `log_byte` quantity against this data's byte count.
        let logsData: Data

        // Real trace-metric envelope payload, encoded the same way the SDK batches metrics. We
        // assert the recorded `trace_metric_byte` quantity against this data's byte count.
        let metricsData: Data

        let queue = DispatchQueue(label: "SentryHttpTransportTests", qos: .userInitiated, attributes: [.concurrent, .initiallyInactive])

        init() throws {
            SentryDependencyContainer.sharedInstance().reachability = reachability
            
            currentDateProvider = TestCurrentDateProvider()

            // Event uses the current date provider of the dependency container. Therefore, we need to set it here.
            SentryDependencyContainer.sharedInstance().dateProvider = currentDateProvider

            event = Event()
            event.message = SentryMessage(formatted: "Some message")
            
            attachmentEnvelopeItem = SentryEnvelopeItem(attachment: TestData.dataAttachment, maxAttachmentSize: 5 * 1_024 * 1_024)!
            
            eventEnvelope = SentryEnvelope(id: event.eventId, items: [SentryEnvelopeItem(event: event), attachmentEnvelopeItem])
            // We are comparing byte data and the `sentAt` header is also set in the transport, so we also need them here in the expected envelope.
            eventEnvelope.header.sentAt = currentDateProvider.date()
            eventWithAttachmentRequest = try buildRequest(eventEnvelope)

            session = SentrySession(releaseName: "2.0.1", distinctId: "some-id")
            sessionEnvelope = SentryEnvelope(id: nil, singleItem: SentryEnvelopeItem(session: session))
            sessionEnvelope.header.sentAt = currentDateProvider.date()
            sessionRequest = try buildRequest(sessionEnvelope)

            let items = [SentryEnvelopeItem(event: event), SentryEnvelopeItem(session: session)]
            eventWithSessionEnvelope = SentryEnvelope(id: event.eventId, items: items)
            eventWithSessionEnvelope.header.sentAt = currentDateProvider.date()
            eventWithSessionRequest = try buildRequest(eventWithSessionEnvelope)

            options = Options()
            options.dsn = SentryHttpTransportTests.dsnAsString
            fileManager = try XCTUnwrap( TestFileManager(options: options, dateProvider: currentDateProvider, dispatchQueueWrapper: dispatchQueueWrapper))

            requestManager = TestRequestManager(session: URLSession(configuration: URLSessionConfiguration.ephemeral))
            
            let currentDate = TestCurrentDateProvider()
            rateLimits = DefaultRateLimits(retryAfterHeaderParser: RetryAfterHeaderParser(httpDateParser: HttpDateParser(), currentDateProvider: currentDate), andRateLimitParser: RateLimitParser(currentDateProvider: currentDate), currentDateProvider: currentDate)
            
            let beforeSendTransaction = SentryDiscardedEvent(reason: SentryDiscardReason.beforeSend.name, category: SentryDataCategory.transaction.name, quantity: 2)
            let sampleRateTransaction = SentryDiscardedEvent(reason: SentryDiscardReason.sampleRate.name, category: SentryDataCategory.transaction.name, quantity: 1)
            let rateLimitBackoffError = SentryDiscardedEvent(reason: SentryDiscardReason.rateLimitBackoff.name, category: SentryDataCategory.error.name, quantity: 1)
            
            clientReport = SentryClientReport(discardedEvents: [
                beforeSendTransaction,
                sampleRateTransaction,
                rateLimitBackoffError
            ], dateProvider: SentryDependencyContainer.sharedInstance().dateProvider)
            
            let clientReportEnvelopeItems = [
                SentryEnvelopeItem(event: event),
                attachmentEnvelopeItem,
                SentryEnvelopeItem(clientReport: clientReport)
            ]
            clientReportEnvelope = SentryEnvelope(id: event.eventId, items: clientReportEnvelopeItems)
            clientReportEnvelope.header.sentAt = currentDateProvider.date()
            clientReportRequest = try buildRequest(clientReportEnvelope)

            var logsBuffer = InMemoryInternalTelemetryBuffer<SentryLog>()
            try logsBuffer.append(SentryLog(timestamp: Date(timeIntervalSince1970: 0), traceId: .empty, level: .info, body: "log 1", attributes: [:]))
            try logsBuffer.append(SentryLog(timestamp: Date(timeIntervalSince1970: 0), traceId: .empty, level: .warn, body: "log 2", attributes: [:]))
            logsData = logsBuffer.batchedData

            var metricsBuffer = InMemoryInternalTelemetryBuffer<SentryMetric>()
            try metricsBuffer.append(SentryMetric(timestamp: Date(timeIntervalSince1970: 0), traceId: .empty, name: "metric.one", value: .counter(1), unit: nil, attributes: [:]))
            try metricsBuffer.append(SentryMetric(timestamp: Date(timeIntervalSince1970: 0), traceId: .empty, name: "metric.two", value: .gauge(2), unit: nil, attributes: [:]))
            metricsData = metricsBuffer.batchedData
        }

        func getLogsEnvelope() -> SentryEnvelope {
            let logItem = SentryEnvelopeItem(
                type: SentryEnvelopeItemTypes.log,
                data: logsData,
                contentType: "application/vnd.sentry.items.log+json",
                itemCount: 2
            )
            return SentryEnvelope(id: nil, singleItem: logItem)
        }

        func getMetricsEnvelope() -> SentryEnvelope {
            let metricItem = SentryEnvelopeItem(
                type: SentryEnvelopeItemTypes.traceMetric,
                data: metricsData,
                contentType: "application/vnd.sentry.items.trace-metric+json",
                itemCount: 2
            )
            return SentryEnvelope(id: nil, singleItem: metricItem)
        }

        func getHighPriorityEnvelope() -> SentryEnvelope {
            let event = Event(level: .fatal)
            event.isFatalEvent = true
            return SentryEnvelope(event: event)
        }

        func getTransactionEnvelope() -> SentryEnvelope {
            let tracer = SentryTracer(transactionContext: TransactionContext(name: "SomeTransaction", operation: "SomeOperation"), hub: nil)
            
            let child1 = tracer.startChild(operation: "child1")
            let child2 = tracer.startChild(operation: "child2")
            let child3 = tracer.startChild(operation: "child3")
            
            child1.finish()
            child2.finish()
            child3.finish()
            
            tracer.finish()
            
            let transaction = Transaction(
                trace: tracer,
                children: [child1, child2, child3]
            )
            
            let transactionEnvelope = SentryEnvelope(id: transaction.eventId, items: [SentryEnvelopeItem(event: transaction), attachmentEnvelopeItem])
            // We are comparing byte data and the `sentAt` header is also set in the transport, so we also need them here in the expected envelope.
            transactionEnvelope.header.sentAt = currentDateProvider.date()
            
            return transactionEnvelope
        }

        func getSut(
            fileManager: SentryFileManager? = nil,
            dispatchQueueWrapper: SentryDispatchQueueWrapper? = nil,
            reachability: SentryReachability? = nil
        ) throws -> Transport {
            return SentryHttpTransportWrapper.make(
                dsn: try XCTUnwrap(options.parsedDsn),
                sendClientReports: options.sendClientReports,
                cachedEnvelopeSendDelay: 0.0,
                dateProvider: currentDateProvider,
                fileManager: fileManager ?? self.fileManager,
                requestManager: requestManager,
                requestBuilder: requestBuilder,
                rateLimits: rateLimits,
                envelopeRateLimit: EnvelopeRateLimit(rateLimits: rateLimits),
                dispatchQueueWrapper: dispatchQueueWrapper ?? self.dispatchQueueWrapper,
                reachability: reachability ?? self.reachability
            )
        }
    }

    private class func dsn() throws -> SentryDsn {
        try TestConstants.dsn(username: "SentryHttpTransportTests")
    }

    private class func buildRequest(_ envelope: SentryEnvelope) throws -> URLRequest {
        let envelopeData = try XCTUnwrap(SentrySerializationSwift.data(with: envelope))
        return try SentryURLRequestFactory.envelopeRequest(with: dsn(), data: envelopeData)
    }

    private var fixture: Fixture!
    private var sut: Transport!

    override func setUpWithError() throws {
        try super.setUpWithError()
        fixture = try Fixture()
        fixture.fileManager.deleteAllEnvelopes()
        fixture.requestManager.returnResponse(response: HTTPURLResponse())

        sut = try fixture.getSut()
    }

    override func tearDown() {
        super.tearDown()
        fixture.fileManager.deleteAllEnvelopes()
        fixture.requestManager.waitForAllRequests()
        // swiftlint:disable:next avoid_clear_test_state - just disabled to allow adding the SwiftLint rule. Please double check if you can remove this when touching this.
        clearTestState()
    }

    func testInitSendsCachedEnvelopes() throws {
        givenNoInternetConnection()
        sendEventAsync()
        assertEnvelopesStored(envelopeCount: 1)

        waitForAllRequests()
        givenOkResponse()
        let sut = try fixture.getSut()
        XCTAssertNotNil(sut)
        waitForAllRequests()

        assertEnvelopesStored(envelopeCount: 0)
        assertRequestsSent(requestCount: 2)
    }

    func testSendOneEvent() throws {
        sendEvent()

        assertRequestsSent(requestCount: 1)
        try assertEventIsSentAsEnvelope()
        assertEnvelopesStored(envelopeCount: 0)
    }

    func testSendEventWhenSessionRateLimitActive() throws {
        fixture.rateLimits.update(try TestResponseFactory.createRateLimitResponse(headerValue: "1:\(SentryEnvelopeItemTypes.session):key"))

        sendEvent()

        try assertEventIsSentAsEnvelope()
        assertEnvelopesStored(envelopeCount: 0)
    }

    @available(iOS 16.0, *)
    func testSendEventWithSession_SentInOneEnvelope() throws {
        sut.send(envelope: fixture.eventWithSessionEnvelope)
        waitForAllRequests()

        assertRequestsSent(requestCount: 1)
        assertEnvelopesStored(envelopeCount: 0)

        try assertEventAndSessionAreSentInOneEnvelope()
    }
    
    func testSendEventWithFaultyNSUrlRequest() {
        let envelope = SentryEnvelope(event: TestConstants.eventWithSerializationError)
        sut.send(envelope: envelope)

        assertRequestsSent(requestCount: 1)
    }
    
    func testSendEventWithSession_RateLimitForEventIsActive_OnlySessionSent() throws {
        try givenRateLimitResponse(forCategory: "error")
        sendEvent()

        sut.send(envelope: fixture.eventWithSessionEnvelope)
        waitForAllRequests()

        assertRequestsSent(requestCount: 2)
        assertEnvelopesStored(envelopeCount: 0)

        // Envelope with only session and client report is sent
        let discardedError = SentryDiscardedEvent(reason: SentryDiscardReason.rateLimitBackoff.name, category: SentryDataCategory.error.name, quantity: 1)
        let clientReport = SentryClientReport(discardedEvents: [discardedError], dateProvider: SentryDependencyContainer.sharedInstance().dateProvider)
        let envelopeItems = [
            SentryEnvelopeItem(session: fixture.session),
            SentryEnvelopeItem(clientReport: clientReport)
        ]
        let envelope = SentryEnvelope(id: fixture.event.eventId, items: envelopeItems)
        envelope.header.sentAt = fixture.currentDateProvider.date()
        let request = try SentryHttpTransportTests.buildRequest(envelope)

        let actualData = try XCTUnwrap(request.httpBody)
        let expectedData = try XCTUnwrap(fixture.requestManager.requests.last?.httpBody)
        let decompressedActualData = try XCTUnwrap(sentry_unzippedData(actualData))
        let decompressedExpectedData = try XCTUnwrap(sentry_unzippedData(expectedData))
        let actualEnvelope = try XCTUnwrap(SentrySerializationSwift.envelope(with: decompressedActualData))
        let expectedEnvelope = try XCTUnwrap(SentrySerializationSwift.envelope(with: decompressedExpectedData))
        try EnvelopeUtils.assertEnvelope(expected: expectedEnvelope, actual: actualEnvelope)
    }
    
    func testSendAllCachedEvents() throws {
        givenNoInternetConnection()
        sendEvent()

        try givenRateLimitResponse(forCategory: "someCat")
        sendEnvelope()

        XCTAssertEqual(3, fixture.requestManager.requests.count)
        assertEnvelopesStored(envelopeCount: 0)
    }

    func testSendAllCachedEnvelopes() {
        givenNoInternetConnection()
        let envelope = SentryEnvelope(session: SentrySession(releaseName: "1.9.0", distinctId: "some-id"))
        sendEnvelope(envelope: envelope)
        sendEnvelope()

        givenOkResponse()
        sendEvent()

        XCTAssertEqual(5, fixture.requestManager.requests.count)
        assertEnvelopesStored(envelopeCount: 0)
    }

    func testSendCachedButNotReady() {
        givenNoInternetConnection()
        sendEnvelope()

        fixture.requestManager.isReady = false
        givenOkResponse()
        sendEvent()

        XCTAssertEqual(1, fixture.requestManager.requests.count)
        assertEnvelopesStored(envelopeCount: 2)
    }

    func testSendCachedEventsButRateLimitIsActive() throws {
        givenNoInternetConnection()
        sendEvent()

        // Rate limit changes between sending the event succesfully
        // and calling sending all events. This can happen when for
        // example when multiple requests run in parallel.
        try givenRateLimitResponse(forCategory: "error")
        sendEvent()

        XCTAssertEqual(3, fixture.requestManager.requests.count)
        assertEnvelopesStored(envelopeCount: 0)
    }

    func testRateLimitGetsActiveWhileSendAllEvents() throws {
        givenNoInternetConnection()
        sendEvent()
        sendEvent()
        sendEvent()

        // 7 envelopes are saved in the FileManager
        // The next envelope is stored as well and now all 4 should be sent.
        // The first stored envelope from the FileManager is sent normally and for the
        // second envelope the response contains a rate limit.
        // Now 2 envelopes are still to be sent, but they get discarded cause of the
        // active rate limit.

        // First rate limit gets active with the second response.
        let rateLimitResponse = try TestResponseFactory.createRateLimitResponse(headerValue: "1::key")
        var i = -1
        fixture.requestManager.returnResponse { () -> HTTPURLResponse? in
            i += 1
            if i == 0 {
                return HTTPURLResponse()
            } else {
                return rateLimitResponse
            }
        }

        sendEvent()

        XCTAssertEqual(5, fixture.requestManager.requests.count)
        assertEnvelopesStored(envelopeCount: 0)
    }

    func testSendAllEventsAllEventsDeletedWhenNotReady() throws {
        givenNoInternetConnection()
        sendEvent()
        sendEvent()
        assertEnvelopesStored(envelopeCount: 2)

        try givenRateLimitResponse(forCategory: "error")
        sendEvent()
        assertEnvelopesStored(envelopeCount: 0)
    }

    func testSendEventWithRetryAfterResponse() throws {
        fixture.requestManager.nextError = NSError(domain: "something", code: 12)
        
        let response = try givenRetryAfterResponse()

        sendEvent()

        assertRateLimitUpdated(response: response)
        try assertClientReportNotStoredInMemory()
    }

    func testSendEventWithRateLimitResponse() throws {
        let response = try givenRateLimitResponse(forCategory: SentryEnvelopeItemTypes.session)

        sendEvent()

        assertRateLimitUpdated(response: response)
        try assertClientReportNotStoredInMemory()
    }

    func testSendEventWithRateLimitResponse_WithoutError() throws {
        let response = try givenRateLimitResponse(forCategory: SentryEnvelopeItemTypes.session)

        sendEvent()

        assertRateLimitUpdated(response: response)
        try assertClientReportNotStoredInMemory()
    }

    func testSendEventWithMetricBucketRateLimitResponse() throws {
        let response = try givenRateLimitResponse(forCategory: SentryEnvelopeItemTypes.session)

        sendEvent()

        assertRateLimitUpdated(response: response)
        try assertClientReportNotStoredInMemory()
    }

    func testSendEnvelopeWithRetryAfterResponse() throws {
        let response = try givenRetryAfterResponse()

        sendEnvelope()

        assertRateLimitUpdated(response: response)
    }

    func testSendEnvelopeWithRateLimitResponse() throws {
        let response = try givenRateLimitResponse(forCategory: SentryEnvelopeItemTypes.session)

        sendEnvelope()

        assertRateLimitUpdated(response: response)
    }

    func testRateLimitForEvent() throws {
        try givenRateLimitResponse(forCategory: "error")

        sendEvent()

        assertRequestsSent(requestCount: 1)

        // Retry-After almost expired
        let date = fixture.currentDateProvider.date()
        fixture.currentDateProvider.setDate(date: date.addingTimeInterval(0.999))
        sendEvent()

        assertRequestsSent(requestCount: 2)

        // Retry-After expired
        fixture.currentDateProvider.setDate(date: date.addingTimeInterval(1))
        sendEvent()

        assertRequestsSent(requestCount: 3)
    }

    func testSendOneEnvelope() {
        sendEnvelope()

        assertRequestsSent(requestCount: 1)
    }

    func testActiveRateLimitForAllEnvelopeItems() throws {
        try givenRateLimitResponse(forCategory: "error")
        sendEvent()

        sendEnvelope()

        assertRequestsSent(requestCount: 1)
        assertEnvelopesStored(envelopeCount: 0)
    }

    func testActiveRateLimitForSomeEnvelopeItems() throws {
        try givenRateLimitResponse(forCategory: "error")
        sendEvent()

        sendEnvelopeWithSession()

        assertRequestsSent(requestCount: 2)
        assertEnvelopesStored(envelopeCount: 0)
    }

    func testActiveRateLimitForAllCachedEnvelopeItems() throws {
        givenNoInternetConnection()
        sendEnvelope()

        try givenRateLimitResponse(forCategory: "error")
        sendEvent()

        assertRequestsSent(requestCount: 3)
        assertEnvelopesStored(envelopeCount: 0)

        // Make sure that the next calls to sendAllCachedEnvelopes go via
        // dispatchQueue.dispatchAfter, and doesn't just execute it immediately
        XCTAssertEqual(fixture.dispatchQueueWrapper.dispatchAfterInvocations.count, 2)
        XCTAssertEqual(fixture.dispatchQueueWrapper.dispatchAfterInvocations.first?.interval, 0.0)
    }

    func testActiveRateLimitForSomeCachedEnvelopeItems() throws {
        givenNoInternetConnection()
        sendEvent()
        sut.send(envelope: fixture.eventWithSessionEnvelope)
        waitForAllRequests()

        try givenRateLimitResponse(forCategory: "error")
        sendEvent()

        assertRequestsSent(requestCount: 5)
        assertEnvelopesStored(envelopeCount: 0)

        let sessionEnvelope = SentryEnvelope(id: fixture.event.eventId, singleItem: SentryEnvelopeItem(session: fixture.session))
        sessionEnvelope.header.sentAt = fixture.currentDateProvider.date()
        let sessionData = try XCTUnwrap(SentrySerializationSwift.data(with: sessionEnvelope))
        let sessionRequest = try XCTUnwrap(SentryURLRequestFactory.envelopeRequest(with: SentryHttpTransportTests.dsn(), data: sessionData))

        if fixture.requestManager.requests.invocations.count > 3 {
            let unzippedBody = try XCTUnwrap(sentry_unzippedData(XCTUnwrap(sessionRequest.httpBody)))
            let requestUnzippedBody = try XCTUnwrap(sentry_unzippedData(XCTUnwrap(XCTUnwrap(fixture.requestManager.requests.invocations.element(at: 3)).httpBody)))
            let actualEnvelope = try XCTUnwrap(SentrySerializationSwift.envelope(with: unzippedBody))
            let expectedEnvelope = try XCTUnwrap(SentrySerializationSwift.envelope(with: requestUnzippedBody))
            try EnvelopeUtils.assertEnvelope(expected: expectedEnvelope, actual: actualEnvelope)
        } else {
            XCTFail("Expected a fourth invocation")
        }
    }

    func testAllCachedEnvelopesCantDeserializeEnvelope() throws {
        let path = try XCTUnwrap(fixture.fileManager.store(TestConstants.envelope))
        let faultyEnvelope = Data([0x70, 0xa3, 0x10, 0x45])
        try faultyEnvelope.write(to: URL(fileURLWithPath: path))

        sendEvent()

        assertRequestsSent(requestCount: 1)
        assertEnvelopesStored(envelopeCount: 0)
    }
    
    func testFailureToStoreEvenlopeEventStillSendsRequest() throws {
        let fileManger = try TestFileManager(options: fixture.options, dateProvider: fixture.currentDateProvider, dispatchQueueWrapper: fixture.dispatchQueueWrapper)
        fileManger.storeEnvelopePathNil = true // Failure to store envelope returns nil path
        let sut = try fixture.getSut(fileManager: fileManger)

        sut.send(envelope: fixture.eventEnvelope)
        
        XCTAssertEqual(fileManger.storeEnvelopeInvocations.count, 1)
        assertRequestsSent(requestCount: 1)
    }

    func testSendEnvelope_whenHighPriorityEnvelopeCantBeStored_shouldSendItBeforeOlderCachedEnvelopes() throws {
        // -- Arrange --
        let fileManager = try TestFileManager(options: fixture.options, dateProvider: fixture.currentDateProvider, dispatchQueueWrapper: fixture.dispatchQueueWrapper)
        let sut = try fixture.getSut(fileManager: fileManager)
        let olderEnvelope = SentryEnvelope(event: Event())
        let highPriorityEnvelope = fixture.getHighPriorityEnvelope()

        givenNoInternetConnection()
        sut.send(envelope: olderEnvelope)
        waitForAllRequests()

        // -- Act --
        givenOkResponse()
        fileManager.storeEnvelopePathNil = true
        sut.send(envelope: highPriorityEnvelope)
        waitForAllRequests()

        // -- Assert --
        // Envelopes that can't be stored are sent before any cached envelope, so the high-priority
        // envelope doesn't need to be tracked by path.
        let expectedEventIds = [
            olderEnvelope.header.eventId,
            highPriorityEnvelope.header.eventId,
            olderEnvelope.header.eventId
        ]
        XCTAssertEqual(expectedEventIds, try sentEnvelopeEventIds())
    }

    func testSendCachedEnvelopesFirst() throws {
        givenNoInternetConnection()
        sendEvent()

        givenOkResponse()
        sendEnvelopeWithSession()

        fixture.requestManager.waitForAllRequests()
        XCTAssertEqual(3, fixture.requestManager.requests.count)
        try compareEnvelopes(fixture.eventWithAttachmentRequest.httpBody, try XCTUnwrap(fixture.requestManager.requests.invocations.element(at: 1)).httpBody, message: "Cached envelope was not sent first.")

        if fixture.requestManager.requests.invocations.count > 2 {
            try compareEnvelopes(fixture.sessionRequest.httpBody, try XCTUnwrap(fixture.requestManager.requests.invocations.element(at: 2)).httpBody, message: "Cached envelope was not sent first.")
        } else {
            XCTFail("Expected a third invocation")
        }
    }
    
    func testSendEnvelope_whenRelaunched_shouldSelectCrashBeforeBacklog() throws {
        // -- Arrange --
        let older = SentryEnvelope(event: Event())
        let crash = fixture.getHighPriorityEnvelope()
        fixture.fileManager.store(older)
        fixture.fileManager.store(crash)

        // -- Act --
        sut = try fixture.getSut()
        waitForAllRequests()

        // -- Assert --
        XCTAssertEqual(try sentEnvelopeEventIds(), [crash.header.eventId, older.header.eventId])
    }

    func testSendEnvelope_whenCrashFiltered_shouldKeepSessionInNormalOrder() throws {
        // -- Arrange --
        let older = fixture.getTransactionEnvelope()
        fixture.fileManager.store(older)
        fixture.rateLimits.update(try TestResponseFactory.createRateLimitResponse(headerValue: "60:error:key"))
        let crash = fixture.getHighPriorityEnvelope()
        let envelope = SentryEnvelope(header: crash.header, items: crash.items + fixture.sessionEnvelope.items)

        // -- Act --
        sendEnvelope(envelope: envelope)

        // -- Assert --
        XCTAssertEqual(try sentEnvelopeEventIds(), [older.header.eventId, crash.header.eventId])
    }

    func testSendEnvelope_whenAttachmentFiltered_shouldKeepCrashPriority() throws {
        // -- Arrange --
        let older = SentryEnvelope(event: Event())
        fixture.fileManager.store(older)
        fixture.rateLimits.update(try TestResponseFactory.createRateLimitResponse(headerValue: "60:attachment:key"))
        let crash = fixture.getHighPriorityEnvelope()
        let envelope = SentryEnvelope(header: crash.header, items: crash.items + [fixture.attachmentEnvelopeItem])

        // -- Act --
        sendEnvelope(envelope: envelope)

        // -- Assert --
        XCTAssertEqual(try sentEnvelopeEventIds(), [crash.header.eventId, older.header.eventId])
    }

    func testSendEnvelope_whenEnvelopeIsHighPriority_shouldSendItBeforeOlderCachedEnvelopes() throws {
        // -- Arrange --
        let olderEnvelope1 = SentryEnvelope(event: Event())
        let olderEnvelope2 = SentryEnvelope(event: Event())
        let crashEnvelope = fixture.getHighPriorityEnvelope()

        givenNoInternetConnection()
        sendEnvelope(envelope: olderEnvelope1)
        sendEnvelope(envelope: olderEnvelope2)

        // -- Act --
        sendEnvelope(envelope: crashEnvelope)
        givenOkResponse()
        XCTAssertEqual(.success, sut.flush(fixture.flushTimeout))
        waitForAllRequests()

        // -- Assert --
        let expectedEventIds = [
            olderEnvelope1.header.eventId,
            olderEnvelope1.header.eventId,
            // The crash envelope is sent first while offline and when retrying.
            crashEnvelope.header.eventId,
            crashEnvelope.header.eventId,
            olderEnvelope1.header.eventId,
            olderEnvelope2.header.eventId
        ]
        XCTAssertEqual(expectedEventIds, try sentEnvelopeEventIds())
        assertEnvelopesStored(envelopeCount: 0)
    }

    func testSendEnvelope_whenHighPriorityEnvelopeFileWasDeleted_shouldSendOldestCachedEnvelope() throws {
        // -- Arrange --
        let olderEnvelope = SentryEnvelope(event: Event())
        let crashEnvelope = fixture.getHighPriorityEnvelope()

        givenNoInternetConnection()
        sendEnvelope(envelope: olderEnvelope)
        sendEnvelope(envelope: crashEnvelope)

        let crashEnvelopePath = try XCTUnwrap(fixture.fileManager.getAllEnvelopes().last).path
        fixture.fileManager.removeFile(atPath: crashEnvelopePath)

        // -- Act --
        givenOkResponse()
        XCTAssertEqual(.success, sut.flush(fixture.flushTimeout))
        waitForAllRequests()

        // -- Assert --
        let expectedEventIds = [
            olderEnvelope.header.eventId,
            crashEnvelope.header.eventId,
            olderEnvelope.header.eventId
        ]
        XCTAssertEqual(expectedEventIds, try sentEnvelopeEventIds())
        assertEnvelopesStored(envelopeCount: 0)
    }

    func testSendEnvelope_whenCacheIsFull_shouldEvictHighPriorityEnvelopeInWriteOrder() throws {
        // -- Arrange --
        let options = Options()
        options.dsn = SentryHttpTransportTests.dsnAsString
        options.maxCacheItems = 2
        let fileManager = try TestFileManager(options: options, dateProvider: fixture.currentDateProvider, dispatchQueueWrapper: fixture.dispatchQueueWrapper)
        let sut = try fixture.getSut(fileManager: fileManager)

        let crashEnvelope = fixture.getHighPriorityEnvelope()
        let newerEnvelope1 = SentryEnvelope(event: Event())
        let newerEnvelope2 = SentryEnvelope(event: Event())

        givenNoInternetConnection()

        // -- Act --
        sut.send(envelope: crashEnvelope)
        waitForAllRequests()
        sut.send(envelope: newerEnvelope1)
        waitForAllRequests()
        sut.send(envelope: newerEnvelope2)
        waitForAllRequests()

        // -- Assert --
        let storedEventIds = fileManager.getAllEnvelopes().map {
            SentrySerializationSwift.envelope(with: $0.contents)?.header.eventId
        }
        XCTAssertEqual([newerEnvelope1.header.eventId, newerEnvelope2.header.eventId], storedEventIds)

        let expectedEventIds = [
            crashEnvelope.header.eventId,
            crashEnvelope.header.eventId,
            newerEnvelope1.header.eventId
        ]
        XCTAssertEqual(expectedEventIds, try sentEnvelopeEventIds())
    }

    func testSendEnvelope_whenInitEvictedDuringCrashRequest_shouldSendInitOnce() throws {
        // -- Arrange --
        fixture.options.maxCacheItems = 2
        let files = try SentryFileManager(options: fixture.options, dateProvider: fixture.currentDateProvider, dispatchQueueWrapper: fixture.dispatchQueueWrapper)
        sut = try fixture.getSut(fileManager: files)
        files.store(fixture.sessionEnvelope)
        fixture.session.endCrashed(withTimestamp: fixture.currentDateProvider.date())
        let crash = fixture.getHighPriorityEnvelope()
        let envelope = SentryEnvelope(header: crash.header, items: crash.items + [SentryEnvelopeItem(session: fixture.session)])
        fixture.requestManager.waitForResponseDispatchGroup = true
        fixture.requestManager.responseDispatchGroup.enter()

        // -- Act --
        sut.send(envelope: envelope)
        let inFlight = fixture.requestManager.requests.invocations.count
        files.store(SentryEnvelope(event: Event()))
        fixture.requestManager.responseDispatchGroup.leave()
        waitForAllRequests()

        // -- Assert --
        XCTAssertEqual(inFlight, 1)
        let eventIds = try sentEnvelopeEventIds()
        XCTAssertEqual(try XCTUnwrap(eventIds.first), crash.header.eventId)
        XCTAssertEqual(eventIds.filter { $0 == crash.header.eventId }.count, 1)
        let sessions = try fixture.requestManager.requests.invocations.flatMap { request -> [SentrySession] in
            let data = try XCTUnwrap(sentry_unzippedData(try XCTUnwrap(request.httpBody)))
            let sent = try XCTUnwrap(SentrySerializationSwift.envelope(with: data))
            return sent.items.compactMap { item in
                guard item.type() == SentryEnvelopeItemTypes.session, let payload = item.data else { return nil }
                return SentrySerializationSwift.session(with: payload)
            }
        }
        XCTAssertEqual(sessions.filter { $0.sessionId == fixture.session.sessionId && $0.flagInit?.boolValue == true }.count, 1)
        XCTAssertTrue(files.getAllEnvelopes().isEmpty)
    }

    func testStartupWait_whenCrashCannotBeStored_shouldWaitForResponse() throws {
        // -- Arrange --
        let files = try XCTUnwrap(fixture.fileManager as? TestFileManager)
        files.storeEnvelopePathNil = true
        fixture.requestManager.waitForResponseDispatchGroup = true
        fixture.requestManager.responseDispatchGroup.enter()
        sut.send(envelope: fixture.getHighPriorityEnvelope())

        // -- Act --
        let result = SentryHttpTransportWrapper.waitForPriorityEnvelopes(0, onTransport: try XCTUnwrap(sut))
        fixture.requestManager.responseDispatchGroup.leave()
        waitForAllRequests()

        // -- Assert --
        XCTAssertFalse(result)
        XCTAssertTrue(SentryHttpTransportWrapper.waitForPriorityEnvelopes(fixture.flushTimeout, onTransport: try XCTUnwrap(sut)))
    }

    func testStartupWait_whenUnstoredCrashIsQueuedBehindRequest_shouldStayPending() throws {
        // -- Arrange --
        let files = try XCTUnwrap(fixture.fileManager as? TestFileManager)
        let crash = fixture.getHighPriorityEnvelope()
        fixture.requestManager.waitForResponseDispatchGroup = true
        fixture.requestManager.responseDispatchGroup.enter()
        sut.send(envelope: fixture.eventEnvelope)
        files.storeEnvelopePathNil = true

        // -- Act --
        sut.send(envelope: crash)
        let result = SentryHttpTransportWrapper.waitForPriorityEnvelopes(0, onTransport: try XCTUnwrap(sut))
        fixture.requestManager.responseDispatchGroup.leave()
        waitForAllRequests()

        // -- Assert --
        XCTAssertFalse(result)
        XCTAssertEqual(try sentEnvelopeEventIds(), [fixture.event.eventId, crash.header.eventId])
    }

    func testWaitForPriorityEnvelopes_whenOlderEnvelopesAreCached_shouldReturnAfterHighPriorityEnvelopeIsSent() throws {
        // -- Arrange --
        let olderEnvelope1 = SentryEnvelope(event: Event())
        let olderEnvelope2 = SentryEnvelope(event: Event())
        let crashEnvelope = fixture.getHighPriorityEnvelope()

        givenNoInternetConnection()
        sendEnvelope(envelope: olderEnvelope1)
        sendEnvelope(envelope: olderEnvelope2)
        sendEnvelope(envelope: crashEnvelope)

        // Defer sending the next envelope after each completion so waitForPriorityEnvelopes would time
        // out if it waited for the older cached envelopes.
        fixture.dispatchQueueWrapper.dispatchAfterExecutesBlock = false
        givenOkResponse()

        // -- Act --
        let flushResult = SentryHttpTransportWrapper.waitForPriorityEnvelopes(fixture.flushTimeout, onTransport: try XCTUnwrap(sut))

        // -- Assert --
        XCTAssertTrue(flushResult)
        assertEnvelopesStored(envelopeCount: 2)
        XCTAssertEqual(crashEnvelope.header.eventId, try XCTUnwrap(sentEnvelopeEventIds().last))

        // Older envelopes continue draining once the scheduled delay fires.
        fixture.dispatchQueueWrapper.dispatchAfterExecutesBlock = true
        fixture.dispatchQueueWrapper.invokeLastDispatchAfter()
        waitForAllRequests()
        assertEnvelopesStored(envelopeCount: 0)
    }

    func testWaitForPriorityEnvelopes_whenNoHighPriorityEnvelopesExist_shouldReturnWithoutDrainingOlderEnvelopes() throws {
        // -- Arrange --
        let olderEnvelope1 = SentryEnvelope(event: Event())
        let olderEnvelope2 = SentryEnvelope(event: Event())

        givenNoInternetConnection()
        sendEnvelope(envelope: olderEnvelope1)
        sendEnvelope(envelope: olderEnvelope2)

        fixture.dispatchQueueWrapper.dispatchAfterExecutesBlock = false
        givenOkResponse()

        // -- Act --
        let flushResult = SentryHttpTransportWrapper.waitForPriorityEnvelopes(fixture.flushTimeout, onTransport: try XCTUnwrap(sut))

        // -- Assert --
        // waitForPriorityEnvelopes stops waiting immediately when no crash envelopes are pending,
        // without waiting for older envelopes to finish draining.
        XCTAssertTrue(flushResult)
        waitForAllRequests()
        assertEnvelopesStored(envelopeCount: 1)
    }

    func testRecordLostEvent_SendingEvent_AttachesClientReport() throws {
        try givenRecordedLostEvents()
        
        sendEvent()
        
        let actualEventRequest = fixture.requestManager.requests.last
        try compareEnvelopes(fixture.clientReportRequest.httpBody, actualEventRequest?.httpBody, message: "Client report not sent.")
    }
    
    func testRecordLostEvent_SendingEvent_ClearsLostEvents() throws {
        try givenRecordedLostEvents()
        
        sendEvent()
        
        // Second envelope item doesn't contain client reports
        sendEvent()
        try assertEventIsSentAsEnvelope()
    }
    
    func testRecordLostEvent_NoInternet_StoredWithEnvelope() throws {
        givenNoInternetConnection()
        try givenRecordedLostEvents()

        sendEvent()
        givenOkResponse()
        sendEvent()
        
        let actualEventRequest = fixture.requestManager.requests.first
        try compareEnvelopes(fixture.clientReportRequest.httpBody, actualEventRequest?.httpBody, message: "Client report not sent.")
    }
    
    func testEventRateLimited_RecordsLostEvent() throws {
        let rateLimitBackoffError = SentryDiscardedEvent(reason: SentryDiscardReason.rateLimitBackoff.name, category: SentryDataCategory.error.name, quantity: 1)
        let clientReport = SentryClientReport(discardedEvents: [rateLimitBackoffError], dateProvider: SentryDependencyContainer.sharedInstance().dateProvider)
        
        let clientReportEnvelopeItems = [
            fixture.attachmentEnvelopeItem,
            SentryEnvelopeItem(clientReport: clientReport)
        ]
        let clientReportEnvelope = SentryEnvelope(id: fixture.event.eventId, items: clientReportEnvelopeItems)
        clientReportEnvelope.header.sentAt = fixture.currentDateProvider.date()
        let clientReportRequest = try SentryHttpTransportTests.buildRequest(clientReportEnvelope)

        try givenRateLimitResponse(forCategory: "error")
        sendEvent()
        sendEvent()
        
        let actualEventRequest = fixture.requestManager.requests.last
        try compareEnvelopes(clientReportRequest.httpBody, actualEventRequest?.httpBody, message: "Client report not sent.")
    }
    
    func testTransactionRateLimited_RecordsLostSpans() throws {
        let clientReport = SentryClientReport(
            discardedEvents: [
                SentryDiscardedEvent(reason: SentryDiscardReason.rateLimitBackoff.name, category: SentryDataCategory.transaction.name, quantity: 1),
                SentryDiscardedEvent(reason: SentryDiscardReason.rateLimitBackoff.name, category: SentryDataCategory.span.name, quantity: 4)
            ],
            dateProvider: SentryDependencyContainer.sharedInstance().dateProvider
        )
        
        let clientReportEnvelopeItems = [
            fixture.attachmentEnvelopeItem,
            SentryEnvelopeItem(clientReport: clientReport)
        ]
        
        let transactionEnvelope = fixture.getTransactionEnvelope()
        
        let clientReportEnvelope = SentryEnvelope(id: transactionEnvelope.header.eventId, items: clientReportEnvelopeItems)
        clientReportEnvelope.header.sentAt = fixture.currentDateProvider.date()
        let clientReportRequest = try SentryHttpTransportTests.buildRequest(clientReportEnvelope)

        try givenRateLimitResponse(forCategory: "transaction")
        
        sut.send(envelope: transactionEnvelope)
        waitForAllRequests()
        
        sut.send(envelope: transactionEnvelope)
        waitForAllRequests()
        
        let actualEventRequest = fixture.requestManager.requests.last
        try compareEnvelopes(clientReportRequest.httpBody, actualEventRequest?.httpBody, message: "Client report not sent.")
    }

    func testLogsRateLimited_RecordsLostLogBytes() throws {
        try givenRateLimitResponse(forCategory: "log_item")

        sut.send(envelope: fixture.getLogsEnvelope())
        waitForAllRequests()

        sut.send(envelope: fixture.getLogsEnvelope())
        waitForAllRequests()

        let dict = Dynamic(sut).discardedEvents.asDictionary as? [String: SentryDiscardedEvent]
        XCTAssertNotNil(dict)

        let logItem = try XCTUnwrap(dict?["log_item:ratelimit_backoff"])
        XCTAssertEqual(2, logItem.quantity)

        let logByte = try XCTUnwrap(dict?["log_byte:ratelimit_backoff"])
        XCTAssertEqual(UInt(fixture.logsData.count), logByte.quantity)
    }

    func testMetricsRateLimited_RecordsLostTraceMetricBytes() throws {
        // -- Arrange --
        try givenRateLimitResponse(forCategory: "trace_metric")

        // -- Act --
        sut.send(envelope: fixture.getMetricsEnvelope())
        waitForAllRequests()

        sut.send(envelope: fixture.getMetricsEnvelope())
        waitForAllRequests()

        // -- Assert --
        let dict = Dynamic(sut).discardedEvents.asDictionary as? [String: SentryDiscardedEvent]
        XCTAssertNotNil(dict)

        let traceMetric = try XCTUnwrap(dict?["trace_metric:ratelimit_backoff"])
        XCTAssertEqual(2, traceMetric.quantity)

        let traceMetricByte = try XCTUnwrap(dict?["trace_metric_byte:ratelimit_backoff"])
        XCTAssertEqual(UInt(fixture.metricsData.count), traceMetricByte.quantity)
    }

    func testCacheFull_RecordsLostEvent() {
        givenNoInternetConnection()
        for _ in 0...fixture.options.maxCacheItems {
            sendEventAsync()
        }
        
        waitForAllRequests()
        
        let dict = Dynamic(sut).discardedEvents.asDictionary as? [String: SentryDiscardedEvent]
        XCTAssertNotNil(dict)
        XCTAssertEqual(2, dict?.count)
        
        let deletedError = dict?["error:cache_overflow"]
        let attachment = dict?["attachment:cache_overflow"]
        XCTAssertEqual(1, deletedError?.quantity)
        XCTAssertEqual(1, attachment?.quantity)
    }
    
    func testCacheFull_RecordsLostSpans() {
        givenNoInternetConnection()
        for _ in 0...fixture.options.maxCacheItems {
            sut.send(envelope: fixture.getTransactionEnvelope())
        }
        
        waitForAllRequests()
        
        let dict = Dynamic(sut).discardedEvents.asDictionary as? [String: SentryDiscardedEvent]
        XCTAssertNotNil(dict)
        XCTAssertEqual(3, dict?.count)
        
        let transaction = dict?["transaction:cache_overflow"]
        let span = dict?["span:cache_overflow"]
        let attachment = dict?["attachment:cache_overflow"]
        XCTAssertEqual(1, transaction?.quantity)
        XCTAssertEqual(4, span?.quantity)
        XCTAssertEqual(1, attachment?.quantity)
    }

    func testCacheFull_RecordsLostLogBytes() throws {
        givenNoInternetConnection()
        for _ in 0...fixture.options.maxCacheItems {
            sut.send(envelope: fixture.getLogsEnvelope())
        }

        waitForAllRequests()

        let dict = Dynamic(sut).discardedEvents.asDictionary as? [String: SentryDiscardedEvent]
        XCTAssertNotNil(dict)
        XCTAssertEqual(2, dict?.count)

        let logItem = try XCTUnwrap(dict?["log_item:cache_overflow"])
        XCTAssertEqual(2, logItem.quantity)

        let logByte = try XCTUnwrap(dict?["log_byte:cache_overflow"])
        XCTAssertEqual(UInt(fixture.logsData.count), logByte.quantity)
    }

    func testCacheFull_RecordsLostTraceMetricBytes() throws {
        // -- Arrange --
        givenNoInternetConnection()

        // -- Act --
        for _ in 0...fixture.options.maxCacheItems {
            sut.send(envelope: fixture.getMetricsEnvelope())
        }

        waitForAllRequests()

        // -- Assert --
        let dict = Dynamic(sut).discardedEvents.asDictionary as? [String: SentryDiscardedEvent]
        XCTAssertNotNil(dict)
        XCTAssertEqual(2, dict?.count)

        let traceMetric = try XCTUnwrap(dict?["trace_metric:cache_overflow"])
        XCTAssertEqual(2, traceMetric.quantity)

        let traceMetricByte = try XCTUnwrap(dict?["trace_metric_byte:cache_overflow"])
        XCTAssertEqual(UInt(fixture.metricsData.count), traceMetricByte.quantity)
    }

    func testRecordLostEvent_WithQuantityGreaterOne_AccumulatesByQuantity() {
        sut.recordLostEvent(.span, reason: .rateLimitBackoff, quantity: 4)
        sut.recordLostEvent(.span, reason: .rateLimitBackoff, quantity: 4)

        let dict = Dynamic(sut).discardedEvents.asDictionary as? [String: SentryDiscardedEvent]
        XCTAssertEqual(8, dict?["span:ratelimit_backoff"]?.quantity)
    }

    func testRecordLostEvent_MixingQuantityOneAndGreaterOne_AccumulatesByQuantity() {
        sut.recordLostEvent(.span, reason: .sendError, quantity: 10)
        sut.recordLostEvent(.span, reason: .sendError)
        sut.recordLostEvent(.span, reason: .sendError, quantity: 5)

        let dict = Dynamic(sut).discardedEvents.asDictionary as? [String: SentryDiscardedEvent]
        XCTAssertEqual(16, dict?["span:send_error"]?.quantity)
    }

    func testRecordLostEvent_DefaultQuantityOverload_AccumulatesByOne() {
        sut.recordLostEvent(.error, reason: .rateLimitBackoff)
        sut.recordLostEvent(.error, reason: .rateLimitBackoff)
        sut.recordLostEvent(.error, reason: .rateLimitBackoff)

        let dict = Dynamic(sut).discardedEvents.asDictionary as? [String: SentryDiscardedEvent]
        XCTAssertEqual(3, dict?["error:ratelimit_backoff"]?.quantity)
    }

    func testRecordLostEvent_DifferentCategoriesAndReasons_StayInSeparateBuckets() {
        sut.recordLostEvent(.span, reason: .rateLimitBackoff, quantity: 4)
        sut.recordLostEvent(.span, reason: .cacheOverflow, quantity: 2)
        sut.recordLostEvent(.error, reason: .rateLimitBackoff, quantity: 3)

        let dict = Dynamic(sut).discardedEvents.asDictionary as? [String: SentryDiscardedEvent]
        XCTAssertEqual(3, dict?.count)
        XCTAssertEqual(4, dict?["span:ratelimit_backoff"]?.quantity)
        XCTAssertEqual(2, dict?["span:cache_overflow"]?.quantity)
        XCTAssertEqual(3, dict?["error:ratelimit_backoff"]?.quantity)
    }

    func testSendEnvelopesConcurrent() {
        fixture.requestManager.responseDelay = 0.0001

        let queue = fixture.queue

        let loopCount = 21

        let expectation = XCTestExpectation(description: "Send envelopes concurrently")
        expectation.expectedFulfillmentCount = loopCount

        for _ in 0..<loopCount {
            queue.async {
                do {
                    try self.givenRecordedLostEvents()
                    self.sendEventAsync()
                } catch {
                    XCTFail("givenRecordedLostEvents threw error: \(error)")
                }
                expectation.fulfill()
            }
        }

        queue.activate()
        wait(for: [expectation], timeout: 10)

        waitForAllRequests()

        XCTAssertEqual(self.fixture.requestManager.requests.count, loopCount)
    }
    
    func testBuildingRequestFails_DeletesEnvelopeAndSendsNext() {
        givenNoInternetConnection()
        sendEvent()
        
        fixture.requestBuilder.shouldFailWithError = true
        sendEvent()
        assertEnvelopesStored(envelopeCount: 0)
        assertRequestsSent(requestCount: 1)
    }
    
    func testSendEnvelope_HTTPResponse199_DoesNotDeleteEnvelopeAndStopsSending() throws {
        // Arrange
        let sentryUrl = try XCTUnwrap(URL(string: "https://sentry.io"))
        let response = HTTPURLResponse(url: sentryUrl, statusCode: 199, httpVersion: nil, headerFields: nil)
        
        fixture.requestManager.returnResponse(response: response)
        
        // Act
        sendEvent()
        
        // Assert
        assertEnvelopesStored(envelopeCount: 1)
        assertRequestsSent(requestCount: 1)
        try assertClientReportNotStoredInMemory()
    }
    
    func testSendEnvelope_HTTPResponse200_DeletesEnvelopeAndStopsSending() throws {
        // Arrange
        let sentryUrl = try XCTUnwrap(URL(string: "https://sentry.io"))
        let response = HTTPURLResponse(url: sentryUrl, statusCode: 200, httpVersion: nil, headerFields: nil)

        fixture.requestManager.returnResponse(response: response)
        
        // Act
        sendEvent()
        
        // Assert
        assertEnvelopesStored(envelopeCount: 0)
        assertRequestsSent(requestCount: 1)
        try assertClientReportNotStoredInMemory()
    }

    func testSendEnvelope_HTTPResponse201_DeletesEnvelopeAndStopsSending() throws {
        // Arrange
        let sentryUrl = try XCTUnwrap(URL(string: "https://sentry.io"))
        let response = HTTPURLResponse(url: sentryUrl, statusCode: 201, httpVersion: nil, headerFields: nil)

        fixture.requestManager.returnResponse(response: response)

        // Act
        sendEvent()

        // Assert
        assertEnvelopesStored(envelopeCount: 0)
        assertRequestsSent(requestCount: 1)
        try assertClientReportNotStoredInMemory()
    }

    func testSendEnvelope_HTTPResponse300_DoesNotDeleteEnvelopeAndStopsSending() throws {
        // Arrange
        let sentryUrl = try XCTUnwrap(URL(string: "https://sentry.io"))
        let response = HTTPURLResponse(url: sentryUrl, statusCode: 300, httpVersion: nil, headerFields: nil)

        fixture.requestManager.returnResponse(response: response)

        // Act
        sendEvent()

        // Assert
        assertEnvelopesStored(envelopeCount: 1)
        assertRequestsSent(requestCount: 1)
        try assertClientReportNotStoredInMemory()
    }

    func testSendEnvelope_HTTPResponse400_DeletesEnvelopeRecordsClientReportAndStopsSending() throws {
        // Arrange
        let sentryUrl = try XCTUnwrap(URL(string: "https://sentry.io"))
        let response = HTTPURLResponse(url: sentryUrl, statusCode: 400, httpVersion: nil, headerFields: nil)

        fixture.requestManager.returnResponse(response: response)

        // Act
        sendEvent()

        // Assert
        assertEnvelopesStored(envelopeCount: 0)
        assertRequestsSent(requestCount: 1)
        try assertClientReportStoredInMemory()
    }

    func testSendEnvelope_HTTPResponse429_DeletesEnvelopeRecordsClientReportAndStopsSending() throws {
        // Arrange
        let sentryUrl = try XCTUnwrap(URL(string: "https://sentry.io"))
        let response = HTTPURLResponse(url: sentryUrl, statusCode: 429, httpVersion: nil, headerFields: nil)

        fixture.requestManager.returnResponse(response: response)

        // Act
        sendEvent()

        // Assert
        assertEnvelopesStored(envelopeCount: 0)
        assertRequestsSent(requestCount: 1)
        try assertClientReportNotStoredInMemory()
    }

    func testSendEnvelope_HTTPResponse413_DeletesEnvelopeRecordsClientReportAndStopsSending() throws {
        // Arrange
        let logOutput = TestLogOutput()
        SentrySDKLog.setLogOutput(logOutput)
        SentrySDKLog.configureLog(true, diagnosticLevel: .error)

        let sentryUrl = try XCTUnwrap(URL(string: "https://sentry.io"))
        let response = HTTPURLResponse(url: sentryUrl, statusCode: SentryHttpStatusCode.contentTooLarge.rawValue, httpVersion: nil, headerFields: nil)

        fixture.requestManager.returnResponse(response: response)

        // Act
        sendEvent()

        // Assert
        // HTTP 413 Content Too Large should delete the envelope (no retry)
        assertEnvelopesStored(envelopeCount: 0)
        assertRequestsSent(requestCount: 1)
        // Client report should be recorded with send_error reason
        try assertClientReportStoredInMemory()

        // Assert that error was logged with size and item types
        let logMessages = logOutput.loggedMessages.filter {
            $0.contains("[Sentry] [error]") &&
            $0.contains("Upstream returned HTTP 413 Content Too Large") &&
            $0.contains("The envelope size in bytes (compressed):") &&
            $0.contains("item types (")
        }
        XCTAssertEqual(logMessages.count, 1, "HTTP 413 should log error message")
    }

    /// We are very well aware that 599 doesn't exist, but we only use it for testing purposes
    func testSendEnvelope_HTTPResponse599_DeletesEnvelopeRecordsClientReportAndStopsSending() throws {
        // Arrange
        let sentryUrl = try XCTUnwrap(URL(string: "https://sentry.io"))
        let response = HTTPURLResponse(url: sentryUrl, statusCode: 599, httpVersion: nil, headerFields: nil)

        fixture.requestManager.returnResponse(response: response)

        // Act
        sendEvent()

        // Assert
        assertEnvelopesStored(envelopeCount: 0)
        assertRequestsSent(requestCount: 1)
        try assertClientReportStoredInMemory()
    }

    func testDeallocated_CachedEnvelopesNotAllSent() throws {
        givenNoInternetConnection()
        givenCachedEvents(amount: 10)
    
        givenOkResponse()
        fixture.dispatchQueueWrapper.dispatchAfterExecutesBlock = false
        
        // Interact with sut in extra function so ARC deallocates it
        func getSut() throws {
            let sut = try fixture.getSut()
            sut.send(envelope: fixture.eventEnvelope)
            waitForAllRequests()
        }
        try getSut()

        for dispatchAfterBlock in fixture.dispatchQueueWrapper.dispatchAfterInvocations.invocations {
            dispatchAfterBlock.block()
        }
        
        // The amount of sent envelopes is non deterministic as it depends on how fast ARC deallocates the sut above.
        // We only want to ensure that not all envelopes are sent, so 7 should be fine.
        XCTAssertLessThan(7, fixture.fileManager.getAllEnvelopes().count)
    }
    
    func testBuildingRequestFailsAndRateLimitActive_RecordsLostEvents() throws {
        try givenRateLimitResponse(forCategory: "error")
        sendEvent()
        
        fixture.requestBuilder.shouldFailWithError = true
        sendEvent()
        
        let dict = Dynamic(sut).discardedEvents.asDictionary as? [String: SentryDiscardedEvent]
        XCTAssertNotNil(dict)
        XCTAssertEqual(1, dict?.count)
        
        let attachment = dict?["attachment:send_error"]
        XCTAssertEqual(1, attachment?.quantity)
        
        assertEnvelopesStored(envelopeCount: 0)
        assertRequestsSent(requestCount: 1)
    }
    
    func testBuildingRequestFails_RecordsLostSpans() throws {
        sendTransaction()
        
        fixture.requestBuilder.shouldFailWithError = true
        sendTransaction()
        
        let dict = Dynamic(sut).discardedEvents.asDictionary as? [String: SentryDiscardedEvent]
        XCTAssertNotNil(dict)
        XCTAssertEqual(3, dict?.count)
        
        let transaction = try XCTUnwrap(dict?["transaction:send_error"])
        XCTAssertEqual(1, transaction.quantity)
        
        let span = try XCTUnwrap(dict?["span:send_error"])
        XCTAssertEqual(4, span.quantity)
        
        let attachment = try XCTUnwrap(dict?["attachment:send_error"])
        XCTAssertEqual(1, attachment.quantity)

        assertEnvelopesStored(envelopeCount: 0)
        assertRequestsSent(requestCount: 1)
    }

    func testBuildingRequestFails_RecordsLostLogBytes() throws {
        sut.send(envelope: fixture.getLogsEnvelope())
        waitForAllRequests()

        fixture.requestBuilder.shouldFailWithError = true
        sut.send(envelope: fixture.getLogsEnvelope())
        waitForAllRequests()

        let dict = Dynamic(sut).discardedEvents.asDictionary as? [String: SentryDiscardedEvent]
        XCTAssertNotNil(dict)
        XCTAssertEqual(2, dict?.count)

        let logItem = try XCTUnwrap(dict?["log_item:send_error"])
        XCTAssertEqual(2, logItem.quantity)

        let logByte = try XCTUnwrap(dict?["log_byte:send_error"])
        XCTAssertEqual(UInt(fixture.logsData.count), logByte.quantity)

        assertEnvelopesStored(envelopeCount: 0)
        assertRequestsSent(requestCount: 1)
    }

    func testBuildingRequestFails_RecordsLostTraceMetricBytes() throws {
        // -- Arrange --
        sut.send(envelope: fixture.getMetricsEnvelope())
        waitForAllRequests()
        fixture.requestBuilder.shouldFailWithError = true

        // -- Act --
        sut.send(envelope: fixture.getMetricsEnvelope())
        waitForAllRequests()

        // -- Assert --
        let dict = Dynamic(sut).discardedEvents.asDictionary as? [String: SentryDiscardedEvent]
        XCTAssertNotNil(dict)
        XCTAssertEqual(2, dict?.count)

        let traceMetric = try XCTUnwrap(dict?["trace_metric:send_error"])
        XCTAssertEqual(2, traceMetric.quantity)

        let traceMetricByte = try XCTUnwrap(dict?["trace_metric_byte:send_error"])
        XCTAssertEqual(UInt(fixture.metricsData.count), traceMetricByte.quantity)

        assertEnvelopesStored(envelopeCount: 0)
        assertRequestsSent(requestCount: 1)
    }

    func testBuildingRequestFails_ClientReportNotRecordedAsLostEvent() throws {
        fixture.requestBuilder.shouldFailWithError = true
        sendEvent()
        sendEvent()
        
        let dict = Dynamic(sut).discardedEvents.asDictionary as? [String: SentryDiscardedEvent]
        XCTAssertNotNil(dict)
        XCTAssertEqual(2, dict?.count)
        
        let event = try XCTUnwrap(dict?["error:send_error"])
        let attachment = try XCTUnwrap(dict?["attachment:send_error"])
        XCTAssertEqual(1, event.quantity)
        XCTAssertEqual(1, attachment.quantity)
        
        assertEnvelopesStored(envelopeCount: 0)
        assertRequestsSent(requestCount: 0)
    }
    
    func testRequestManagerReturnsErroredResponse_RecordsLostEvent() throws {
        try givenErrorResponse()

        sendEvent()
        
        try assertClientReportStoredInMemory()
    }

    func testRequestManagerReturnsErroredResponseAndError_RecordsLostEvent() throws {
        try givenErrorResponse()
        fixture.requestManager.nextError = NSError(domain: "something", code: 12)

        sendEvent()

        try assertClientReportStoredInMemory()
    }

    func testRequestManagerReturnsErrorWithOKResponse_RecordsNoLostEvent() throws {
        fixture.requestManager.nextError = NSError(domain: "something", code: 12)

        sendEvent()

        try assertClientReportNotStoredInMemory()
    }

    func testRequestManagerReturnsErroredResponse_ClientReportNotRecordedAsLostEvent() throws {
        try givenErrorResponse()

        sendEvent()
        sendEvent()
        
        try assertClientReportStoredInMemory()
    }
    
    func testRequestManagerReturnsErroredResponse_WithLogs_RecordsEveryBatchedLog() throws {
        // -- Arrange --
        try givenErrorResponse()

        // -- Act --
        sut.send(envelope: fixture.getLogsEnvelope())
        waitForAllRequests()

        // -- Assert --
        let dict = Dynamic(sut).discardedEvents.asDictionary as? [String: SentryDiscardedEvent]
        XCTAssertEqual(2, dict?.count)

        let logItem = try XCTUnwrap(dict?["log_item:send_error"])
        XCTAssertEqual(2, logItem.quantity)

        let logByte = try XCTUnwrap(dict?["log_byte:send_error"])
        XCTAssertEqual(UInt(fixture.logsData.count), logByte.quantity)
    }

    func testRequestManagerReturnsErroredResponse_WithMetrics_RecordsEveryBatchedMetric() throws {
        // -- Arrange --
        try givenErrorResponse()

        // -- Act --
        sut.send(envelope: fixture.getMetricsEnvelope())
        waitForAllRequests()

        // -- Assert --
        let dict = Dynamic(sut).discardedEvents.asDictionary as? [String: SentryDiscardedEvent]
        XCTAssertEqual(2, dict?.count)

        let traceMetric = try XCTUnwrap(dict?["trace_metric:send_error"])
        XCTAssertEqual(2, traceMetric.quantity)

        let traceMetricByte = try XCTUnwrap(dict?["trace_metric_byte:send_error"])
        XCTAssertEqual(UInt(fixture.metricsData.count), traceMetricByte.quantity)
    }

    func testRequestManagerReturnsErroredResponse_WithFiveLogs_RecordsQuantityOfFive() throws {
        // -- Arrange --
        try givenErrorResponse()
        var logsBuffer = InMemoryInternalTelemetryBuffer<SentryLog>()
        for index in 0..<5 {
            try logsBuffer.append(SentryLog(timestamp: Date(timeIntervalSince1970: 0), traceId: .empty, level: .info, body: "log \(index)", attributes: [:]))
        }
        let logsData = logsBuffer.batchedData
        let logItem = SentryEnvelopeItem(
            type: SentryEnvelopeItemTypes.log,
            data: logsData,
            contentType: "application/vnd.sentry.items.log+json",
            itemCount: 5
        )

        // -- Act --
        sut.send(envelope: SentryEnvelope(id: nil, singleItem: logItem))
        waitForAllRequests()

        // -- Assert --
        let dict = Dynamic(sut).discardedEvents.asDictionary as? [String: SentryDiscardedEvent]
        XCTAssertEqual(2, dict?.count)

        let discardedLogItem = try XCTUnwrap(dict?["log_item:send_error"])
        XCTAssertEqual(5, discardedLogItem.quantity)

        let logByte = try XCTUnwrap(dict?["log_byte:send_error"])
        XCTAssertEqual(UInt(logsData.count), logByte.quantity)
    }

    func testRequestManagerReturnsErroredResponse_WithThreeMetrics_RecordsQuantityOfThree() throws {
        // -- Arrange --
        try givenErrorResponse()
        var metricsBuffer = InMemoryInternalTelemetryBuffer<SentryMetric>()
        for index in 0..<3 {
            try metricsBuffer.append(SentryMetric(timestamp: Date(timeIntervalSince1970: 0), traceId: .empty, name: "metric.\(index)", value: .counter(1), unit: nil, attributes: [:]))
        }
        let metricsData = metricsBuffer.batchedData
        let metricItem = SentryEnvelopeItem(
            type: SentryEnvelopeItemTypes.traceMetric,
            data: metricsData,
            contentType: "application/vnd.sentry.items.trace-metric+json",
            itemCount: 3
        )

        // -- Act --
        sut.send(envelope: SentryEnvelope(id: nil, singleItem: metricItem))
        waitForAllRequests()

        // -- Assert --
        let dict = Dynamic(sut).discardedEvents.asDictionary as? [String: SentryDiscardedEvent]
        XCTAssertEqual(2, dict?.count)

        let traceMetric = try XCTUnwrap(dict?["trace_metric:send_error"])
        XCTAssertEqual(3, traceMetric.quantity)

        let traceMetricByte = try XCTUnwrap(dict?["trace_metric_byte:send_error"])
        XCTAssertEqual(UInt(metricsData.count), traceMetricByte.quantity)
    }

    func testRequestManagerReturnsErroredResponse_WithFourStreamedSpans_RecordsSpanQuantityOfFour() throws {
        // -- Arrange --
        try givenErrorResponse()
        let spanItem = SentryEnvelopeItem(
            type: SentryEnvelopeItemTypes.span,
            data: Data("{\"items\":[{},{},{},{}]}".utf8),
            contentType: "application/vnd.sentry.items.span.v2+json",
            itemCount: 4
        )

        // -- Act --
        sut.send(envelope: SentryEnvelope(id: nil, singleItem: spanItem))
        waitForAllRequests()

        // -- Assert --
        let dict = Dynamic(sut).discardedEvents.asDictionary as? [String: SentryDiscardedEvent]
        XCTAssertEqual(1, dict?.count)

        let discardedSpan = try XCTUnwrap(dict?["span:send_error"])
        XCTAssertEqual(4, discardedSpan.quantity)
    }

    func testRequestManagerReturnsErroredResponse_WithLogsWithoutItemCount_RecordsQuantityOfOne() throws {
        // -- Arrange --
        try givenErrorResponse()
        let logItem = SentryEnvelopeItem(type: SentryEnvelopeItemTypes.log, data: fixture.logsData, addPlatform: false)

        // -- Act --
        sut.send(envelope: SentryEnvelope(id: nil, singleItem: logItem))
        waitForAllRequests()

        // -- Assert --
        let dict = Dynamic(sut).discardedEvents.asDictionary as? [String: SentryDiscardedEvent]
        let discardedLogItem = try XCTUnwrap(dict?["log_item:send_error"])
        XCTAssertEqual(1, discardedLogItem.quantity)
    }

    func testSendClientReportsDisabled_DoesNotRecordLostEvents() throws {
        fixture.options.sendClientReports = false
        sut = try fixture.getSut()
        try givenErrorResponse()

        sendEvent()
        
        try assertClientReportNotStoredInMemory()
    }
    
    func testSendClientReportsDisabled_DoesSendClientReport() throws {
        try givenErrorResponse()
        sendEvent()
        
        givenOkResponse()
        fixture.options.sendClientReports = false
        sut = try fixture.getSut()
        sendEvent()
        
        try assertEventIsSentAsEnvelope()
    }
    
    func testFlush_BlocksCallingThread_TimesOut() {
        givenCachedEvents(amount: 5)
        fixture.requestManager.responseDelay = fixture.flushTimeout * 2

        let expectation = XCTestExpectation(description: "Flush should time out")
        DispatchQueue.global().async {
            // We don't measure how long the flushing blocks the calling thread, because we can't test this reliably
            // in CI. We did that previously and it led to flakiness.
            // Furthermore, if the flushing blocks a bit longer than the timeout, it is not huge a problem for this test,
            // as it tests if the flushing actually times out.
            let result = self.sut.flush(0.1)

            XCTAssertEqual(.timedOut, result)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 10.0)

    }
    
    func testFlush_BlocksCallingThread_FinishesFlushingWhenSent() {
        givenCachedEvents(amount: 1)

        let beforeFlush = SentryDefaultCurrentDateProvider.getAbsoluteTime()
        XCTAssertEqual(.success, sut.flush(fixture.flushTimeout), "Flush should not time out.")
        let blockingDuration = getDurationNs(beforeFlush, SentryDefaultCurrentDateProvider.getAbsoluteTime()).toTimeInterval()
        XCTAssertLessThan(blockingDuration, fixture.flushTimeout)
    }
    
    func testFlush_CalledSequentially_BlocksTwice() {
        givenCachedEvents()

        let beforeFlush = SentryDefaultCurrentDateProvider.getAbsoluteTime()
        XCTAssertEqual(.success, sut.flush(fixture.flushTimeout), "Flush should not time out.")
        XCTAssertEqual(.success, sut.flush(fixture.flushTimeout), "Flush should not time out.")
        let blockingDuration = getDurationNs(beforeFlush, SentryDefaultCurrentDateProvider.getAbsoluteTime()).toTimeInterval()

        XCTAssertLessThan(blockingDuration, fixture.flushTimeout * 2.2,
                          "The blocking duration must not exceed the sum of the maximum flush duration.")
    }

#if !os(watchOS)
    func testConnectivityChanged_whenCaptureOverlapsEmptyScan_shouldSendEnvelope() throws {
        // -- Arrange --
        let fileManager = EmptyScanBlockingFileManager(
            helper: try SentryFileManagerHelper(options: fixture.options),
            dateProvider: fixture.currentDateProvider,
            dispatchQueueWrapper: fixture.dispatchQueueWrapper
        )
        let transportQueue = SentryDispatchQueueWrapper()
        let transportQueueKey = DispatchSpecificKey<Bool>()
        transportQueue.queue.setSpecific(key: transportQueueKey, value: true)
        sut = try fixture.getSut(fileManager: fileManager, dispatchQueueWrapper: transportQueue)

        let scanStarted = expectation(description: "Connectivity drain found no envelopes")
        let scanFinished = expectation(description: "Connectivity drain returned")
        let resumeScan = DispatchSemaphore(value: 0)
        let captureStored = DispatchSemaphore(value: 0)
        fileManager.onEmptyScan = {
            scanStarted.fulfill()
            if DispatchQueue.getSpecific(key: transportQueueKey) == nil {
                XCTAssertEqual(.success, captureStored.wait(timeout: .now() + 5))
                XCTAssertEqual(1, fileManager.getAllEnvelopes().count)
            }
            _ = resumeScan.wait(timeout: .now() + 5)
        }

        // -- Act --
        DispatchQueue.global().async {
            self.fixture.reachability.triggerNetworkReachable()
            scanFinished.fulfill()
        }
        defer { resumeScan.signal() }
        wait(for: [scanStarted], timeout: 5)

        sut.send(envelope: fixture.eventEnvelope)
        transportQueue.dispatchAsync { captureStored.signal() }
        resumeScan.signal()
        wait(for: [scanFinished], timeout: 5)
        let queueDrained = expectation(description: "Transport queue processed the capture")
        transportQueue.dispatchAsync { queueDrained.fulfill() }
        wait(for: [queueDrained], timeout: 5)
        fixture.requestManager.waitForAllRequests()

        // -- Assert --
        XCTAssertEqual(1, fixture.requestManager.requests.count, "The capture must be sent without another trigger")
        XCTAssertEqual(0, fileManager.getAllEnvelopes().count)
    }

    func testFlush_whenEarlierDrainFindsEmptyCache_shouldNotSucceedBeforeCaptureIsSent() throws {
        // -- Arrange --
        let transportQueue = SentryDispatchQueueWrapper()
        let reachability = TestSentryReachability()
        let sut = try fixture.getSut(dispatchQueueWrapper: transportQueue, reachability: reachability)

        // Queue order: hold, connectivity drain, hold, capture, flush drain.
        let releaseConnectivityDrain = DispatchSemaphore(value: 0)
        let releaseCapture = DispatchSemaphore(value: 0)
        defer {
            releaseConnectivityDrain.signal()
            releaseCapture.signal()
        }
        transportQueue.dispatchAsync { _ = releaseConnectivityDrain.wait(timeout: .now() + 20) }
        reachability.triggerNetworkReachable()
        let connectivityDrainFinished = DispatchSemaphore(value: 0)
        transportQueue.dispatchAsync {
            connectivityDrainFinished.signal()
            _ = releaseCapture.wait(timeout: .now() + 20)
        }
        sut.send(envelope: fixture.eventEnvelope)

        // -- Act & Assert --
        assertFlushWaitsForCapture(
            sut,
            releaseEarlierDrain: releaseConnectivityDrain,
            earlierDrainFinished: connectivityDrainFinished,
            releaseCapture: releaseCapture
        )
    }

    func testFlush_whenPreviousFlushTimedOut_shouldNotSucceedBeforeCaptureIsSent() throws {
        // -- Arrange --
        let transportQueue = SentryDispatchQueueWrapper()
        let sut = try fixture.getSut(dispatchQueueWrapper: transportQueue, reachability: TestSentryReachability())

        // Queue order: hold, timed-out flush's drain, hold, capture, second flush's drain.
        let releaseStaleDrain = DispatchSemaphore(value: 0)
        let releaseCapture = DispatchSemaphore(value: 0)
        defer {
            releaseStaleDrain.signal()
            releaseCapture.signal()
        }
        transportQueue.dispatchAsync { _ = releaseStaleDrain.wait(timeout: .now() + 20) }
        let firstFlushReturned = expectation(description: "First flush returned")
        var firstResult: SentryFlushResult?
        DispatchQueue.global(qos: .default).async(qos: .default, flags: .enforceQoS) {
            firstResult = sut.flush(0.1)
            firstFlushReturned.fulfill()
        }
        wait(for: [firstFlushReturned], timeout: 5)
        XCTAssertEqual(name(of: .timedOut), name(of: firstResult))
        let staleDrainFinished = DispatchSemaphore(value: 0)
        transportQueue.dispatchAsync {
            staleDrainFinished.signal()
            _ = releaseCapture.wait(timeout: .now() + 20)
        }
        sut.send(envelope: fixture.eventEnvelope)

        // -- Act & Assert --
        assertFlushWaitsForCapture(
            sut,
            releaseEarlierDrain: releaseStaleDrain,
            earlierDrainFinished: staleDrainFinished,
            releaseCapture: releaseCapture
        )
    }

    func testSendsWhenNetworkComesBack() {
        givenNoInternetConnection()

        sendEvent()

        XCTAssertEqual(1, fixture.requestManager.requests.count)
        assertEnvelopesStored(envelopeCount: 1)

        givenOkResponse()
        fixture.reachability.triggerNetworkReachable()

        XCTAssertEqual(2, fixture.requestManager.requests.count)
    }
    
    func testDealloc_StopsReachabilityMonitoring() throws {
        func deallocSut() throws {
            _ = try fixture.getSut()
        }
        try deallocSut()

        XCTAssertEqual(1, fixture.reachability.stopMonitoringInvocations.count)
    }
    
    func testDealloc_TriggerNetworkReachable_NoCrash() throws {
        _ = try fixture.getSut()

        fixture.reachability.triggerNetworkReachable()
    }

    func testFlush_whenEarlierFlushCleansUpAfterNextFlushStarts_shouldKeepNextFlushPending() throws {
        // -- Arrange --
        let transportQueue = SentryDispatchQueueWrapper()
        let sut = try fixture.getSut(dispatchQueueWrapper: transportQueue, reachability: TestSentryReachability())

        let firstFlushWaitFinished = DispatchSemaphore(value: 0)
        let releaseFirstCleanup = DispatchSemaphore(value: 0)
        let releaseSecondDrain = DispatchSemaphore(value: 0)
        defer {
            releaseFirstCleanup.signal()
            releaseSecondDrain.signal()
        }
        // Pauses the first flush after its own drain ended it and before its cleanup runs.
        SentryHttpTransportWrapper.setFlushWaitFinishedCallback({
            firstFlushWaitFinished.signal()
            _ = releaseFirstCleanup.wait(timeout: .now() + 20)
        }, onTransport: sut)

        let firstFlushReturned = expectation(description: "First flush returned")
        let secondFlushReturned = expectation(description: "Second flush returned")
        let scenarioFinished = expectation(description: "Scenario finished")
        let firstFlushReturnedSignal = DispatchSemaphore(value: 0)
        var firstResult: SentryFlushResult?
        var secondResult: SentryFlushResult?
        var probeResult: SentryFlushResult?
        var firstPausedInTime = false
        var secondRegisteredInTime = false
        var firstReturnedInTime = false

        // -- Act --
        // The blocking waits run off the main thread at the transport queue's default QoS. A main thread blocked
        // on a lower QoS is a priority inversion, which Xcode's performance checker reports by stalling the test.
        let defaultQoS = DispatchQueue.global(qos: .default)
        defaultQoS.async(qos: .default, flags: .enforceQoS) {
            firstResult = sut.flush(10)
            firstFlushReturnedSignal.signal()
            firstFlushReturned.fulfill()
        }
        defaultQoS.async(qos: .default, flags: .enforceQoS) {
            firstPausedInTime = firstFlushWaitFinished.wait(timeout: .now() + 5) == .success
            SentryHttpTransportWrapper.setFlushWaitFinishedCallback(nil, onTransport: sut)
            // Holds the queue, so only the first flush's cleanup could end the second flush.
            transportQueue.dispatchAsync { _ = releaseSecondDrain.wait(timeout: .now() + 20) }
            let secondFlushRegistered = DispatchSemaphore(value: 0)
            sut.setStartFlushCallback { secondFlushRegistered.signal() }
            defaultQoS.async(qos: .default, flags: .enforceQoS) {
                secondResult = sut.flush(10)
                secondFlushReturned.fulfill()
            }
            secondRegisteredInTime = secondFlushRegistered.wait(timeout: .now() + 5) == .success
            releaseFirstCleanup.signal()
            firstReturnedInTime = firstFlushReturnedSignal.wait(timeout: .now() + 5) == .success
            probeResult = sut.flush(0)
            releaseSecondDrain.signal()
            scenarioFinished.fulfill()
        }
        wait(for: [firstFlushReturned, scenarioFinished, secondFlushReturned], timeout: 30)

        // -- Assert --
        XCTAssertTrue(firstPausedInTime, "The first flush never finished waiting")
        XCTAssertTrue(secondRegisteredInTime, "The second flush never started")
        XCTAssertTrue(firstReturnedInTime, "The first flush never returned")
        XCTAssertEqual(name(of: .success), name(of: firstResult))
        XCTAssertEqual(name(of: .alreadyFlushing), name(of: probeResult), "The first flush's cleanup must not end the second flush")
        XCTAssertEqual(name(of: .success), name(of: secondResult))
    }

    /// Flushes `sut`, releases `releaseEarlierDrain`, and checks that the flush is still pending once
    /// `earlierDrainFinished` shows that drain has finished while the capture is held. Then releases `releaseCapture`
    /// and asserts that the flush succeeds only once the capture's request was sent.
    private func assertFlushWaitsForCapture(
        _ sut: Transport,
        releaseEarlierDrain: DispatchSemaphore,
        earlierDrainFinished: DispatchSemaphore,
        releaseCapture: DispatchSemaphore,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let flushRegistered = DispatchSemaphore(value: 0)
        sut.setStartFlushCallback { flushRegistered.signal() }
        let flushReturned = expectation(description: "Flush returned")
        let captureReleased = expectation(description: "Capture released")
        var result: SentryFlushResult?
        var requestsAtReturn = -1
        var probeResult: SentryFlushResult?
        var registeredInTime = false
        var earlierDrainFinishedInTime = false

        // The blocking waits run off the main thread at the transport queue's default QoS. A main thread blocked
        // on a lower QoS is a priority inversion, which Xcode's performance checker reports by stalling the test.
        let defaultQoS = DispatchQueue.global(qos: .default)
        defaultQoS.async(qos: .default, flags: .enforceQoS) {
            result = sut.flush(10)
            requestsAtReturn = self.fixture.requestManager.requests.count
            flushReturned.fulfill()
        }
        defaultQoS.async(qos: .default, flags: .enforceQoS) {
            registeredInTime = flushRegistered.wait(timeout: .now() + 5) == .success
            releaseEarlierDrain.signal()
            earlierDrainFinishedInTime = earlierDrainFinished.wait(timeout: .now() + 5) == .success
            // A flush that is still in progress makes another flush return `.alreadyFlushing`.
            probeResult = sut.flush(0)
            releaseCapture.signal()
            captureReleased.fulfill()
        }
        wait(for: [captureReleased, flushReturned], timeout: 20)

        XCTAssertTrue(registeredInTime, "The flush never started", file: file, line: line)
        XCTAssertTrue(earlierDrainFinishedInTime, "The earlier drain never finished", file: file, line: line)
        XCTAssertEqual(name(of: .alreadyFlushing), name(of: probeResult), "The flush must still be pending after the earlier drain finished", file: file, line: line)
        XCTAssertEqual(name(of: .success), name(of: result), file: file, line: line)
        XCTAssertEqual(1, requestsAtReturn, "A successful flush must not return before the captured envelope is sent", file: file, line: line)
    }

    /// `SentryFlushResult` prints only its type name, so failures compare readable names instead.
    private func name(of result: SentryFlushResult?) -> String {
        switch result {
        case .success: return "success"
        case .timedOut: return "timedOut"
        case .alreadyFlushing: return "alreadyFlushing"
        case nil: return "nil"
        }
    }
#endif // !os(watchOS)
    
    private func givenRetryAfterResponse() throws -> HTTPURLResponse {
        let response = try TestResponseFactory.createRetryAfterResponse(headerValue: "1")
        fixture.requestManager.returnResponse(response: response)
        return response
    }

    @discardableResult private func givenRateLimitResponse(forCategory category: String) throws -> HTTPURLResponse {
        let response = try TestResponseFactory.createRateLimitResponse(headerValue: "1:\(category):key")
        fixture.requestManager.returnResponse(response: response)
        return response
    }

    private func givenNoInternetConnection() {
        fixture.requestManager.returnResponse(response: nil)
    }

    private func givenOkResponse() {
        fixture.requestManager.returnResponse(response: HTTPURLResponse())
    }
    
    private func givenCachedEvents(amount: Int = 2) {
        givenNoInternetConnection()
        
        for _ in 0..<amount {
            sendEvent()
        }
        
        givenOkResponse()
    }
    
    private func givenErrorResponse() throws {
        let sentryUrl = try XCTUnwrap(URL(string: "https://sentry.io"))
        let response = HTTPURLResponse(url: sentryUrl, statusCode: 400, httpVersion: nil, headerFields: nil)
        fixture.requestManager.returnResponse(response: response)
    }
    
    private func givenRecordedLostEvents() throws {
        try fixture.clientReport.discardedEvents.forEach { event in
            for _ in 0..<event.quantity {
                sut.recordLostEvent(SentryDataCategory(name: event.category), reason: try XCTUnwrap( sentryDiscardReasonForString(event.reason)))
            }
        }
    }

    private func sentryDiscardReasonForString(_ reason: String) -> SentryDiscardReason? {
        switch reason {
        case SentryDiscardReason.beforeSend.name:
            return .beforeSend
        case SentryDiscardReason.eventProcessor.name:
            return .eventProcessor
        case SentryDiscardReason.sampleRate.name:
            return .sampleRate
        case SentryDiscardReason.networkError.name:
            return .networkError
        case SentryDiscardReason.queueOverflow.name:
            return .queueOverflow
        case SentryDiscardReason.cacheOverflow.name:
            return .cacheOverflow
        case SentryDiscardReason.rateLimitBackoff.name:
            return .rateLimitBackoff
        case SentryDiscardReason.insufficientData.name:
            return .insufficientData
        case SentryDiscardReason.sendError.name:
            return .sendError
        default:
            return nil
        }
    }

    private func waitForAllRequests() {
        fixture.requestManager.waitForAllRequests()
    }

    private func sendEvent() {
        sendEventAsync()
        waitForAllRequests()
    }

    private func sendEventAsync() {
        sut.send(envelope: fixture.eventEnvelope)
    }
    
    private func sendTransaction() {
        sendTransactionAsync()
        waitForAllRequests()
    }
    
    private func sendTransactionAsync() {
        sut.send(envelope: fixture.getTransactionEnvelope())
    }

    private func sendEnvelope(envelope: SentryEnvelope = TestConstants.envelope) {
        sut.send(envelope: envelope)
        waitForAllRequests()
    }

    private func sendEnvelopeWithSession() {
        sut.send(envelope: fixture.sessionEnvelope)
        waitForAllRequests()
    }

    private func assertRateLimitUpdated(response: HTTPURLResponse) {
        XCTAssertEqual(1, fixture.requestManager.requests.count)
        XCTAssertTrue(fixture.rateLimits.isRateLimitActive(.session))
    }

    private func assertRequestsSent(requestCount: Int) {
        XCTAssertEqual(requestCount, fixture.requestManager.requests.count)
    }

    private func assertEventIsSentAsEnvelope() throws {
        let actualEventRequest = fixture.requestManager.requests.last
        try compareEnvelopes(fixture.eventWithAttachmentRequest.httpBody, actualEventRequest?.httpBody, message: "Event was not sent as envelope.")
    }

    @available(iOS 16.0, *)
    private func assertEventAndSessionAreSentInOneEnvelope() throws {
        let actualEventRequest = fixture.requestManager.requests.last
        try compareEnvelopes(fixture.eventWithSessionRequest.httpBody, actualEventRequest?.httpBody, message: "Request for event with session is faulty.")
    }

    private func sentEnvelopeEventIds() throws -> [SentryId?] {
        try fixture.requestManager.requests.invocations.map { request in
            let body = try XCTUnwrap(request.httpBody)
            let envelopeData = try XCTUnwrap(sentry_unzippedData(body))
            return try XCTUnwrap(SentrySerializationSwift.envelope(with: envelopeData)).header.eventId
        }
    }

    private func assertEnvelopesStored(envelopeCount: Int) {
        XCTAssertEqual(envelopeCount, fixture.fileManager.getAllEnvelopes().count)
    }
    
    private func assertClientReportStoredInMemory() throws {
        let dict = try XCTUnwrap(Dynamic(sut).discardedEvents.asDictionary as? [String: SentryDiscardedEvent])
        XCTAssertEqual(2, dict.count)
        
        let event = try XCTUnwrap(dict["error:send_error"])
        let attachment = try XCTUnwrap(dict["attachment:send_error"])
        XCTAssertEqual(1, event.quantity)
        XCTAssertEqual(1, attachment.quantity)
    }
    
    private func assertClientReportNotStoredInMemory() throws {
        let dict = try XCTUnwrap(Dynamic(sut).discardedEvents.asDictionary as? [String: SentryDiscardedEvent])
        XCTAssertEqual(0, dict.count)
    }
}
private final class EmptyScanBlockingFileManager: SentryFileManager {
    var onEmptyScan: (() -> Void)?

    override func getNextEnvelope() -> SentryFileContents? {
        let envelope = super.getNextEnvelope()
        if envelope == nil, let onEmptyScan {
            self.onEmptyScan = nil
            onEmptyScan()
        }
        return envelope
    }
}
// swiftlint:enable file_length
