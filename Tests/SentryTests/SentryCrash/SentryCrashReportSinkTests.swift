#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
@_spi(Private) @testable import SentryTestUtils
import _SentryPrivate
import XCTest

class SentryCrashReportSinkTests: SentrySDKIntegrationTestsBase {
    
    private class Fixture {
        let crashWrapper = TestSentryCrashWrapper(processInfoWrapper: ProcessInfo.processInfo)
        let dispatchQueue = TestSentryDispatchQueueWrapper()
        var priorityWaits: [TimeInterval] = []
        
        var sut: SentryCrashReportSink {
            return getSut(crashHandlerEventSource: TestEventSources.crashHandlerEventSource())
        }

        func getSut(crashHandlerEventSource: SentryCrashHandlerEventSource) -> SentryCrashReportSink {
            return SentryCrashReportSink(
                inAppLogic: inAppLogic,
                crashWrapper: crashWrapper,
                dispatchQueue: dispatchQueue,
                startupCrashFlush: SentryStartupCrashFlush(idleGate: SentryReplayRecoveryIdleGate()),
                crashHandlerEventSource: crashHandlerEventSource
            )
        }

        private let inAppLogic = SentryInAppLogic(inAppIncludes: [])
    }
    
    private var fixture: Fixture!
    
    override func setUp() {
        super.setUp()
        fixture = Fixture()
        
        givenSdkWithHub()
        getTestClient().waitForPriorityEnvelopes = { [weak self] timeout in
            self?.fixture.priorityWaits.append(timeout)
        }
    }
    
    override func tearDown() {
        super.tearDown()
        // swiftlint:disable:next avoid_clear_test_state - just disabled to allow adding the SwiftLint rule. Please double check if you can remove this when touching this.
        clearTestState()
    }
        
    func testFilterReports_whenEventSourceInjected_shouldSubmitReportToItsSink() throws {
        // -- Arrange --
        let eventSourceSink = TestEventSourceSink()
        let sut = fixture.getSut(crashHandlerEventSource: SentryCrashHandlerEventSource(sink: eventSourceSink))

        // -- Act --
        sut.filterReports([[String: Any]()]) { _, _, _ in }

        // -- Assert --
        XCTAssertEqual(eventSourceSink.submittedReports.count, 1)
        let submitted = try XCTUnwrap(eventSourceSink.submittedReports.first)
        XCTAssertEqual(submitted.source, .crashHandler)
        XCTAssertEqual(getTestClient().captureFatalEventInvocations.count, 0)
    }

    func testFilterReports_withScreenShots() {
        filterReportWithAttachment()
        XCTAssertEqual(1, fixture.dispatchQueue.dispatchAsyncCalled)
    }
    
    func testFilterReports_CopyHubScope() {
        SentrySDKInternal.currentHub().scope.setEnvironment("testFilterReports_CopyHubScope")
        
        let expect = expectation(description: "Callback Called")
        
        let report = [String: Any]()
        
        let reportSink = fixture.sut
        reportSink.filterReports([report]) { _, _, _ in
            self.assertFatalEventWithScope { _, scope in
                let data = scope?.serialize()
                XCTAssertEqual(data?["environment"] as? String, "testFilterReports_CopyHubScope")
                expect.fulfill()
            }
        }
                
        wait(for: [expect], timeout: 1)
        
        XCTAssertEqual(1, fixture.dispatchQueue.dispatchAsyncCalled)
    }
    
    func testAppStartCrash_LowerBound_CallsFlush() throws {
        fixture.crashWrapper.internalDurationFromCrashStateInitToLastCrash = 0.001

        filterReportWithAttachment()

        let client = getTestClient()
        XCTAssertEqual(0, client.flushInvocations.count)
        XCTAssertEqual(1, fixture.priorityWaits.count)
        XCTAssertEqual(try XCTUnwrap(fixture.priorityWaits.first), 5, accuracy: 0.001)
        XCTAssertEqual(0, fixture.dispatchQueue.dispatchAsyncCalled)
    }

    func testAppStartCrash_LowerBound_SetsDetectedStartUpCrash() {
        fixture.crashWrapper.internalDurationFromCrashStateInitToLastCrash = 0.001

        filterReportWithAttachment()

        XCTAssertEqual(SentrySDK.detectedStartUpCrash, true)
    }

    func testAppStartCrash_UpperBound_CallsFlush() throws {
        fixture.crashWrapper.internalDurationFromCrashStateInitToLastCrash = 2.0

        filterReportWithAttachment()

        let client = getTestClient()
        XCTAssertEqual(0, client.flushInvocations.count)
        XCTAssertEqual(1, fixture.priorityWaits.count)
        XCTAssertEqual(try XCTUnwrap(fixture.priorityWaits.first), 5, accuracy: 0.001)
        XCTAssertEqual(0, fixture.dispatchQueue.dispatchAsyncCalled)
    }

    func testAppStartCrash_DurationTooSmall_DoesNotCallFlush() {
        fixture.crashWrapper.internalDurationFromCrashStateInitToLastCrash = 0

        filterReportWithAttachment()

        let client = getTestClient()
        XCTAssertEqual(0, client.flushInvocations.count)
        XCTAssertEqual(0, fixture.priorityWaits.count)
        XCTAssertEqual(1, fixture.dispatchQueue.dispatchAsyncCalled)
    }

    func testAppStartCrash_DurationNegative_DoesNotCallFlush() {
        fixture.crashWrapper.internalDurationFromCrashStateInitToLastCrash = -0.001

        filterReportWithAttachment()

        let client = getTestClient()
        XCTAssertEqual(0, client.flushInvocations.count)
        XCTAssertEqual(0, fixture.priorityWaits.count)
        XCTAssertEqual(1, fixture.dispatchQueue.dispatchAsyncCalled)
    }

    func testAppStartCrash_DurationTooBig_DoesNotCallFlush() {
        fixture.crashWrapper.internalDurationFromCrashStateInitToLastCrash = 2.00001

        filterReportWithAttachment()

        let client = getTestClient()
        XCTAssertEqual(0, client.flushInvocations.count)
        XCTAssertEqual(0, fixture.priorityWaits.count)
        XCTAssertEqual(1, fixture.dispatchQueue.dispatchAsyncCalled)
    }
    
    private func filterReportWithAttachment() {
        let report = ["attachments": ["file.png"]]
        fixture.sut.filterReports([report]) { _, _, _ in
            self.assertFatalEventWithScope { _, scope in
                XCTAssertEqual(scope?.attachments.count, 0)
                XCTAssertEqual(scope?.crashReportAttachments.count, 1)
            }
        }
    }
    
    private func getTestClient() -> TestClient {
        let client = SentrySDKInternal.currentHub().getClient() as? TestClient
        
        if client == nil {
            XCTFail("Hub Client is not a `TestClient`")
        }
        
        return client!
    }
}
