#if SWIFT_PACKAGE && !SDK_V10
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
@_spi(Private) @testable import SentryTestUtils
import _SentryPrivate
import Foundation
import XCTest

final class SentryStoredCrashReportProcessorTests: SentrySDKIntegrationTestsBase {
    private final class ClientClearedDuringCapture: TestClient {
        var captureFatalEventInvocationCount = 0

        public override func captureFatalEvent(_ event: Event, with scope: Scope) -> SentryId {
            clearClientWithoutCapturing()
        }

        public override func wrapper_captureFatalEvent(
            _ event: Event,
            session: Any,
            scope: Scope
        ) -> SentryId {
            clearClientWithoutCapturing()
        }

        private func clearClientWithoutCapturing() -> SentryId {
            captureFatalEventInvocationCount += 1
            SentrySDKInternal.currentHub().bindClient(nil)
            return SentryId.empty
        }
    }

    private final class ClientClosedDuringCapture: TestClient {
        public override func captureFatalEvent(_ event: Event, with scope: Scope) -> SentryId {
            closeWithoutCapturing()
        }

        public override func wrapper_captureFatalEvent(
            _ event: Event,
            session: Any,
            scope: Scope
        ) -> SentryId {
            closeWithoutCapturing()
        }

        private func closeWithoutCapturing() -> SentryId {
            close()
            return SentryId.empty
        }
    }

    private final class EmptyCaptureClient: TestClient {
        public override func captureFatalEvent(_ event: Event, with scope: Scope) -> SentryId {
            SentryId.empty
        }

        public override func wrapper_captureFatalEvent(
            _ event: Event,
            session: Any,
            scope: Scope
        ) -> SentryId {
            SentryId.empty
        }
    }

    private var sut: SentryStoredCrashReportProcessor!

    override func setUp() {
        super.setUp()
        givenSdkWithHub()
        sut = SentryStoredCrashReportProcessor(
            inAppLogic: SentryInAppLogic(inAppIncludes: []),
            crashHandlerEventSource: TestEventSources.crashHandlerEventSource(),
            preserveCrashedSessionOnCaptureFailure: true
        )
    }

    func testProcessReport_whenReportIsValid_shouldCaptureFatalEvent() throws {
        let report = try getCrashReport(resource: "Fixtures/crash-report-1")

        try sut.process(report: report)

        assertFatalEventWithScope { event, _ in
            XCTAssertNotNil(event)
        }
    }

    func testProcessReport_whenReportIsValid_shouldMarkEventAsCrash() throws {
        // -- Arrange --
        let report = try getCrashReport(resource: "Resources/crash-report-1")

        // -- Act --
        try sut.process(report: report)

        // -- Assert --
        try assertFatalEventWithScope { event, _ in
            XCTAssertTrue(try XCTUnwrap(event).isCrashEvent)
        }
    }

    func testProcessReport_whenLegacyCompatibleReportContainsAttachments_shouldLoadAttachmentsForCapture() throws {
        // -- Arrange --
        var report = try getCrashReport(resource: "Fixtures/crash-report-1")
        let attachmentPath = "/tmp/legacy-native-report-attachment.png"
        report["attachments"] = [attachmentPath]

        // -- Act --
        try sut.process(report: report)

        // -- Assert --
        try assertFatalEventWithScope { _, scope in
            let attachments = try XCTUnwrap(scope?.crashReportAttachments)
            XCTAssertEqual(attachments.count, 1)
            XCTAssertEqual(attachments.first?.path, attachmentPath)
        }
    }

    func testProcessReport_whenReportStoresRunId_shouldSubmitReportOfCrashHandlerWithRunId() throws {
        // -- Arrange --
        var report = try getCrashReport(resource: "Fixtures/crash-report-1")
        var user = report["user"] as? [AnyHashable: Any] ?? [:]
        user[SentryCurrentRun.userInfoKey] = "crashed-run-id"
        report["user"] = user
        let sink = TestEventSourceSink()
        let processor = SentryStoredCrashReportProcessor(
            inAppLogic: SentryInAppLogic(inAppIncludes: []),
            crashHandlerEventSource: SentryCrashHandlerEventSource(sink: sink),
            preserveCrashedSessionOnCaptureFailure: true
        )

        // -- Act --
        try processor.process(report: report)

        // -- Assert --
        let submitted = try XCTUnwrap(sink.submittedReports.first)
        XCTAssertEqual(submitted.source, .crashHandler)
        XCTAssertEqual(submitted.runId, SentryCurrentRun.ID(rawValue: "crashed-run-id"))
        XCTAssertEqual(submitted.event.level, .fatal)
        guard case let .fatal(_, isRetainedOnFailure) = submitted.kind else {
            return XCTFail("Expected a fatal report")
        }
        XCTAssertTrue(isRetainedOnFailure)
    }

    func testProcessReport_whenMetricKitReportsCrashOfSameRun_shouldNotCaptureItAgain() throws {
        // -- Arrange --
        var report = try getCrashReport(resource: "Fixtures/crash-report-1")
        var user = report["user"] as? [AnyHashable: Any] ?? [:]
        user[SentryCurrentRun.userInfoKey] = "crashed-run-id"
        report["user"] = user
        try sut.process(report: report)
        let client = try XCTUnwrap(SentrySDKInternal.currentHub().getClient() as? TestClient)
        defer { SentryDependencyContainer.sharedInstance().fileManager?.deleteAllFolders() }

        // -- Act --
        let result = SentryDependencyContainer.sharedInstance().eventSourceSink.submit(
            SentryEventSourceReport(
                source: .metricKit,
                kind: .diagnostic(attachments: [], runEnd: .crash(terminationReason: nil)),
                runId: SentryCurrentRun.ID(rawValue: "crashed-run-id"),
                event: Event(level: .error)
            )
        )

        // -- Assert --
        XCTAssertEqual(result, .accepted)
        XCTAssertEqual(client.captureFatalEventInvocations.count, 1)
        XCTAssertEqual(client.captureEventWithScopeInvocations.count, 0)
    }

    func testProcessReport_whenCaptureGateDeclines_shouldReturnGateErrorWithoutCapturing() throws {
        // -- Arrange --
        let report = try getCrashReport(resource: "Fixtures/crash-report-1")
        let client = try XCTUnwrap(SentrySDKInternal.currentHub().getClient() as? TestClient)
        let captureGateError = NSError(domain: "test.capture-gate", code: 1)
        var captureGateInvocationCount = 0

        // -- Act --
        XCTAssertThrowsError(
            try sut.process(report: report) {
                captureGateInvocationCount += 1
                return captureGateError
            }
        ) { error in
            XCTAssertEqual(error as NSError, captureGateError)
        }

        // -- Assert --
        XCTAssertEqual(captureGateInvocationCount, 1)
        XCTAssertEqual(client.captureFatalEventInvocations.count, 0)
    }

    func testProcessReport_whenCurrentHubIsReplacedAtCaptureGate_shouldCaptureWithSnapshottedHub() throws {
        // -- Arrange --
        let oldHub = SentrySDKInternal.currentHub()
        let oldClient = try XCTUnwrap(oldHub.getClient() as? TestClient)
        let replacementClient = try XCTUnwrap(TestClient(options: makeEnabledOptions()))
        let replacementHub = SentryHubInternal(client: replacementClient, andScope: nil)
        let report = try getCrashReport(resource: "Fixtures/crash-report-1")

        // -- Act --
        try sut.process(report: report) {
            SentrySDKInternal.setCurrentHub(replacementHub)
            return nil
        }

        // -- Assert --
        XCTAssertIdentical(SentrySDKInternal.currentHub(), replacementHub)
        XCTAssertEqual(oldClient.captureFatalEventInvocations.count, 1)
        XCTAssertEqual(replacementClient.captureFatalEventInvocations.count, 0)
    }

    func testProcessReport_whenSnapshottedHubIsUnboundAtCaptureGate_shouldReturnMissingClient() throws {
        // -- Arrange --
        let oldHub = SentrySDKInternal.currentHub()
        let oldClient = try XCTUnwrap(oldHub.getClient() as? TestClient)
        let report = try getCrashReport(resource: "Fixtures/crash-report-1")

        // -- Act --
        XCTAssertThrowsError(
            try sut.process(report: report) {
                oldHub.bindClient(nil)
                return nil
            }
        ) { error in
            let error = error as NSError
            XCTAssertEqual(error.domain, SentryStoredCrashReportProcessorErrorDomain)
            XCTAssertEqual(error.code, SentryStoredCrashReportProcessorError.missingClient.rawValue)
        }

        // -- Assert --
        XCTAssertEqual(oldClient.captureFatalEventInvocations.count, 0)
    }

    func testProcessReport_whenCrashedSessionExists_shouldCaptureFatalEventWithSession() throws {
        let client = try XCTUnwrap(SentrySDKInternal.currentHub().getClient() as? TestClient)
        let crashedSession = SentrySession(releaseName: "1.0.0", distinctId: "test-installation")
        crashedSession.endCrashed(withTimestamp: Date())
        client.fileManager.storeCrashedSession(crashedSession)
        let report = try getCrashReport(resource: "Fixtures/crash-report-1")

        try sut.process(report: report)

        XCTAssertEqual(client.captureFatalEventWithSessionInvocations.count, 1)
        let capturedSession = try XCTUnwrap(client.captureFatalEventWithSessionInvocations.first?.session)
        XCTAssertEqual(capturedSession.sessionId, crashedSession.sessionId)
        XCTAssertEqual(capturedSession.status, .crashed)
        XCTAssertNil(client.fileManager.readCrashedSession())
    }

    func testProcessReport_whenClientIsMissing_shouldThrow() {
        SentrySDKInternal.setCurrentHub(SentryHubInternal(client: nil, andScope: nil))

        XCTAssertThrowsError(try sut.process(report: [:])) { error in
            let error = error as NSError
            XCTAssertEqual(error.domain, SentryStoredCrashReportProcessorErrorDomain)
            XCTAssertEqual(error.code, SentryStoredCrashReportProcessorError.missingClient.rawValue)
        }
    }

    func testProcessReport_whenClientIsClearedDuringCaptureWithoutCrashedSession_shouldThrow() throws {
        let client = try XCTUnwrap(ClientClearedDuringCapture(options: makeEnabledOptions()))
        SentrySDKInternal.setCurrentHub(SentryHubInternal(client: client, andScope: nil))
        let report = try getCrashReport(resource: "Fixtures/crash-report-1")

        XCTAssertThrowsError(try sut.process(report: report)) { error in
            let error = error as NSError
            XCTAssertEqual(error.domain, SentryStoredCrashReportProcessorErrorDomain)
            XCTAssertEqual(error.code, SentryStoredCrashReportProcessorError.missingClient.rawValue)
        }
        XCTAssertEqual(client.captureFatalEventInvocationCount, 1)
        XCTAssertNil(SentrySDKInternal.currentHub().getClient())
    }

    func testProcessReport_whenClientIsClearedDuringCaptureWithCrashedSession_shouldThrowAndRetainSession() throws {
        let client = try XCTUnwrap(ClientClearedDuringCapture(options: makeEnabledOptions()))
        SentrySDKInternal.setCurrentHub(SentryHubInternal(client: client, andScope: nil))
        let crashedSession = SentrySession(releaseName: "1.0.0", distinctId: "test-installation")
        crashedSession.endCrashed(withTimestamp: Date())
        client.fileManager.storeCrashedSession(crashedSession)
        let report = try getCrashReport(resource: "Fixtures/crash-report-1")

        XCTAssertThrowsError(try sut.process(report: report)) { error in
            let error = error as NSError
            XCTAssertEqual(error.domain, SentryStoredCrashReportProcessorErrorDomain)
            XCTAssertEqual(error.code, SentryStoredCrashReportProcessorError.missingClient.rawValue)
        }
        XCTAssertEqual(client.captureFatalEventInvocationCount, 1)
        XCTAssertNil(SentrySDKInternal.currentHub().getClient())
        XCTAssertEqual(client.fileManager.readCrashedSession()?.sessionId, crashedSession.sessionId)
    }

    func testProcessReport_whenClientClosesDuringCapture_shouldThrow() throws {
        let client = try XCTUnwrap(ClientClosedDuringCapture(options: makeEnabledOptions()))
        SentrySDKInternal.setCurrentHub(SentryHubInternal(client: client, andScope: nil))
        let report = try getCrashReport(resource: "Fixtures/crash-report-1")

        XCTAssertThrowsError(try sut.process(report: report)) { error in
            let error = error as NSError
            XCTAssertEqual(error.domain, SentryStoredCrashReportProcessorErrorDomain)
            XCTAssertEqual(error.code, SentryStoredCrashReportProcessorError.missingClient.rawValue)
        }
        XCTAssertFalse(client.isEnabled)
        XCTAssertIdentical(SentrySDKInternal.currentHub().getClient(), client)
    }

    func testProcessReport_whenSessionPreservationIsDisabled_shouldDeleteSessionAfterFailedCapture() throws {
        let disabledOptions = makeEnabledOptions()
        disabledOptions.enabled = false
        let client = try XCTUnwrap(EmptyCaptureClient(options: disabledOptions))
        SentrySDKInternal.setCurrentHub(SentryHubInternal(client: client, andScope: nil))
        let crashedSession = SentrySession(releaseName: "1.0.0", distinctId: "test-installation")
        crashedSession.endCrashed(withTimestamp: Date())
        client.fileManager.storeCrashedSession(crashedSession)
        let report = try getCrashReport(resource: "Fixtures/crash-report-1")
        let processor = SentryStoredCrashReportProcessor(
            inAppLogic: SentryInAppLogic(inAppIncludes: []),
            crashHandlerEventSource: TestEventSources.crashHandlerEventSource(),
            preserveCrashedSessionOnCaptureFailure: false
        )

        XCTAssertThrowsError(try processor.process(report: report))
        XCTAssertNil(client.fileManager.readCrashedSession())
    }

    func testProcessReport_whenClientIsDisabledByOptions_shouldThrowAndRetainSession() throws {
        let disabledOptions = makeEnabledOptions()
        disabledOptions.enabled = false
        let client = try XCTUnwrap(EmptyCaptureClient(options: disabledOptions))
        SentrySDKInternal.setCurrentHub(SentryHubInternal(client: client, andScope: nil))
        let crashedSession = SentrySession(releaseName: "1.0.0", distinctId: "test-installation")
        crashedSession.endCrashed(withTimestamp: Date())
        client.fileManager.storeCrashedSession(crashedSession)
        let report = try getCrashReport(resource: "Fixtures/crash-report-1")

        XCTAssertThrowsError(try sut.process(report: report)) { error in
            let error = error as NSError
            XCTAssertEqual(error.domain, SentryStoredCrashReportProcessorErrorDomain)
            XCTAssertEqual(error.code, SentryStoredCrashReportProcessorError.missingClient.rawValue)
        }
        XCTAssertTrue(client.isDisabled)
        XCTAssertEqual(client.fileManager.readCrashedSession()?.sessionId, crashedSession.sessionId)
    }

    func testProcessReport_whenClientHasNoDsn_shouldThrow() throws {
        let client = try XCTUnwrap(EmptyCaptureClient(options: Options()))
        SentrySDKInternal.setCurrentHub(SentryHubInternal(client: client, andScope: nil))
        let report = try getCrashReport(resource: "Fixtures/crash-report-1")

        XCTAssertThrowsError(try sut.process(report: report)) { error in
            let error = error as NSError
            XCTAssertEqual(error.domain, SentryStoredCrashReportProcessorErrorDomain)
            XCTAssertEqual(error.code, SentryStoredCrashReportProcessorError.missingClient.rawValue)
        }
        XCTAssertTrue(client.isDisabled)
    }

    func testProcessReport_whenClientIntentionallyDiscardsEvent_shouldSucceed() throws {
        let client = try XCTUnwrap(EmptyCaptureClient(options: makeEnabledOptions()))
        SentrySDKInternal.setCurrentHub(SentryHubInternal(client: client, andScope: nil))
        let report = try getCrashReport(resource: "Fixtures/crash-report-1")

        XCTAssertNoThrow(try sut.process(report: report))
        XCTAssertFalse(client.isDisabled)
    }

    func testProcessReport_whenConversionFails_shouldThrow() throws {
        let report = try getCrashReport(resource: "Fixtures/Crash-faulty-report")

        XCTAssertThrowsError(try sut.process(report: report)) { error in
            let error = error as NSError
            XCTAssertEqual(error.domain, SentryStoredCrashReportProcessorErrorDomain)
            XCTAssertEqual(error.code, SentryStoredCrashReportProcessorError.conversionFailed.rawValue)
        }
    }

    func testProcessReport_whenConverterRaisesException_shouldTranslateExceptionAndRemainOperational() throws {
        var malformedReport = try getCrashReport(resource: "Fixtures/crash-report-1")
        malformedReport["user"] = "not a dictionary"

        XCTAssertThrowsError(try sut.process(report: malformedReport)) { error in
            let error = error as NSError
            XCTAssertEqual(error.domain, SentryStoredCrashReportProcessorErrorDomain)
            XCTAssertEqual(error.code, SentryStoredCrashReportProcessorError.conversionFailed.rawValue)
        }

        let validReport = try getCrashReport(resource: "Fixtures/crash-report-1")
        XCTAssertNoThrow(try sut.process(report: validReport))
    }

    private func makeEnabledOptions() -> Options {
        let options = Options()
        options.dsn = "https://public@example.com/1"
        return options
    }
}
