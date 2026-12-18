@_spi(Private) import SentryTestUtils
@_spi(Private) @testable import Sentry
import _SentryPrivate
import SentryNativeUtils
import XCTest

final class SentryHttpTransportFlushIntegrationTests: XCTestCase {

    private let flushTimeout: TimeInterval = 5.0

    func testFlush_WhenNoEnvelopes_BlocksAndFinishes() throws {
        let (sut, _, fileManager, _) = try getSut()
        defer { fileManager.deleteAllFolders() }

        let blockingDurations = measureFlushDurations(sut)

        XCTAssertLessThan(median(blockingDurations), 0.1)
    }

    func testFlush_WhenNoInternet_BlocksAndFinishes() throws {
        let (sut, requestManager, fileManager, dispatchQueueWrapper) = try getSut()
        defer { fileManager.deleteAllFolders() }

        requestManager.returnResponse(response: nil)

        sut.send(envelope: SentryEnvelope(event: Event()))
        sut.send(envelope: SentryEnvelope(event: Event()))
        // Wait until the dispatch queue drains to confirm the envelope is stored
        waitForEnvelopeToBeStored(dispatchQueueWrapper)

        let blockingDurations = measureFlushDurations(sut)

        XCTAssertLessThan(median(blockingDurations), 0.1)
    }

    func testFlush_CallingFlushDirectlyAfterCapture_Flushes() throws {
        let (sut, _, fileManager, dispatchQueueWrapper) = try getSut()
        defer { fileManager.deleteAllFolders() }

        for _ in 0..<10 {
            sut.send(envelope: SentryEnvelope(event: Event()))
            // Wait until the dispatch queue drains to confirm the envelope is stored
            waitForEnvelopeToBeStored(dispatchQueueWrapper)

            XCTAssertEqual(sut.flush(self.flushTimeout), .success, "Flush should not time out.")

            XCTAssertEqual(fileManager.getAllEnvelopes().count, 0)
        }
    }

    func testFlushTimesOut_RequestManagerNeverFinishes_FlushingWorksNextTime() throws {
        let (sut, requestManager, fileManager, dispatchQueueWrapper) = try getSut()
        defer { fileManager.deleteAllFolders() }

        requestManager.waitForResponseDispatchGroup = true
        requestManager.responseDispatchGroup.enter()

        requestManager.returnResponse(response: nil)
        sut.send(envelope: SentryEnvelope(event: Event()))
        // Wait until the dispatch queue drains to confirm the envelope is stored
        waitForEnvelopeToBeStored(dispatchQueueWrapper)
        requestManager.returnResponse(response: HTTPURLResponse())

        XCTAssertEqual(sut.flush(0.0), .timedOut, "Flush should time out.")

        requestManager.responseDispatchGroup.leave()

        XCTAssertEqual(sut.flush(self.flushTimeout), .success, "Flush should not time out.")
    }

    func testFlush_CalledMultipleTimes_ImmediatelyReturnsFalse() throws {
        let (sut, requestManager, fileManager, dispatchQueueWrapper) = try getSut()
        defer { fileManager.deleteAllFolders() }

        // This must be long enough that all the threads we start below get to run
        // while the first call to flush is still blocking
        let flushTimeout = 10.0
        requestManager.waitForResponseDispatchGroup = true
        requestManager.responseDispatchGroup.enter()
        
        requestManager.returnResponse(response: nil)
        for _ in 0..<30 {
            sut.send(envelope: SentryEnvelope(event: Event()))
        }
        // Wait until the dispatch queue drains to confirm the envelope is stored
        waitForEnvelopeToBeStored(dispatchQueueWrapper)
        requestManager.returnResponse(response: HTTPURLResponse())

        let initialFlushCallExpectation = XCTestExpectation(description: "Initial flush call should succeed")
        initialFlushCallExpectation.assertForOverFulfill = true

        let ensureFlushingExpectation = XCTestExpectation(description: "Ensure flushing is called")
        ensureFlushingExpectation.assertForOverFulfill = true

        let ensureFlushingQueue = DispatchQueue(label: "First flushing")

        sut.setStartFlushCallback {
            ensureFlushingExpectation.fulfill()
        }

        ensureFlushingQueue.async {
            XCTAssertEqual(.success, sut.flush(flushTimeout), "Initial call to flush should succeed")
            initialFlushCallExpectation.fulfill()
        }

        // Ensure transport is flushing.
        wait(for: [ensureFlushingExpectation], timeout: 10.0)

        // Now the transport should also have left the synchronized block, and the
        // flush should return immediately.

        let loopCount = 2
        let parallelFlushCallsExpectation = XCTestExpectation(description: "Parallel flush calls should return immediately")
        parallelFlushCallsExpectation.expectedFulfillmentCount = loopCount
        parallelFlushCallsExpectation.assertForOverFulfill = true

        let initiallyInactiveQueue = DispatchQueue(label: "testFlush_CalledMultipleTimes_ImmediatelyReturnsFalse", qos: .userInitiated, attributes: [.concurrent, .initiallyInactive])
        for _ in 0..<loopCount {

            initiallyInactiveQueue.async {
                for _ in 0..<10 {
                    XCTAssertEqual(.alreadyFlushing, sut.flush(flushTimeout), "Flush should have returned immediately")
                }

                parallelFlushCallsExpectation.fulfill()
            }
        }

        initiallyInactiveQueue.activate()
        wait(for: [parallelFlushCallsExpectation], timeout: 10.0)

        requestManager.responseDispatchGroup.leave()

        // The initial call to flush is blocking and will take some time to finish.
        // Therefore, we wait at the end of the test.
        wait(for: [initialFlushCallExpectation], timeout: 10.0)
    }

    // We use the test name as part of the DSN to ensure that each test runs in isolation.
    // As we use real dispatch queues it could happen that some delayed operations don't finish before
    // the next test starts. Deleting the envelopes at the end or beginning of the test doesn't help,
    // when some operation is still in flight.
    private func getSut(testName: String = #function) throws -> (Transport, TestRequestManager, SentryFileManager, SentryDispatchQueueWrapper) {
        let options = Options()
        options.debug = true
        options.dsn = TestConstants.dsnAsString(username: "SentryHttpTransportFlushIntegrationTests.\(testName)")

        let currentDate = SentryDefaultCurrentDateProvider()
        let dispatchQueueWrapper = SentryDispatchQueueWrapper()

        let fileManager = try SentryFileManager(
            options: options,
            dateProvider: currentDate,
            dispatchQueueWrapper: dispatchQueueWrapper
        )
        fileManager.deleteAllEnvelopes()

        let requestManager = TestRequestManager(session: URLSession(configuration: URLSessionConfiguration.ephemeral))
        requestManager.returnResponse(response: HTTPURLResponse())

        let rateLimits = DefaultRateLimits(retryAfterHeaderParser: RetryAfterHeaderParser(httpDateParser: HttpDateParser(), currentDateProvider: currentDate), andRateLimitParser: RateLimitParser(currentDateProvider: currentDate), currentDateProvider: currentDate)

        let transport = SentryHttpTransportWrapper.make(
            dsn: try XCTUnwrap(options.parsedDsn),
            sendClientReports: options.sendClientReports,
            cachedEnvelopeSendDelay: 0.0,
            dateProvider: SentryDefaultCurrentDateProvider(),
            fileManager: fileManager,
            requestManager: requestManager,
            requestBuilder: TestNSURLRequestBuilder(),
            rateLimits: rateLimits,
            envelopeRateLimit: EnvelopeRateLimit(rateLimits: rateLimits),
            dispatchQueueWrapper: dispatchQueueWrapper,
            reachability: TestSentryReachability()
        )

        return (transport, requestManager, fileManager, dispatchQueueWrapper)
    }

    /// Calls flush repeatedly and returns how long each call blocked.
    ///
    /// We assert on the median instead of the average: these tests use real dispatch queues and
    /// file IO, so on a busy CI machine a few flush calls can be delayed by the scheduler for
    /// hundreds of milliseconds. A handful of such outliers is enough to push the average over the
    /// limit, while the median still catches the regression we care about, which is every flush
    /// blocking longer than it should.
    private func measureFlushDurations(_ sut: Transport, invocations: Int = 100) -> [TimeInterval] {
        var durations: [TimeInterval] = []
        durations.reserveCapacity(invocations)

        for _ in 0..<invocations {
            let beforeFlush = SentryDefaultCurrentDateProvider.getAbsoluteTime()
            XCTAssertEqual(sut.flush(self.flushTimeout), .success, "Flush should not time out.")
            durations.append(getDurationNs(beforeFlush, SentryDefaultCurrentDateProvider.getAbsoluteTime()).toTimeInterval())
        }

        return durations
    }

    private func median(_ values: [TimeInterval]) -> TimeInterval {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        let middle = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[middle - 1] + sorted[middle]) / 2
        }
        return sorted[middle]
    }

    private func waitForEnvelopeToBeStored(_ dispatchQueueWrapper: SentryDispatchQueueWrapper) {
        // Wait until the dispatch queue drains to confirm the envelope is stored
        let expectation = XCTestExpectation(description: "Envelope sent")
        dispatchQueueWrapper.dispatchAsync {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 10.0)
    }
}
