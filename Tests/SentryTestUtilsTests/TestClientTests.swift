@_spi(Private) @testable import Sentry
@_spi(Private) @testable import SentryTestUtils
import _SentryPrivate
import XCTest

final class TestClientTests: XCTestCase {

    override func tearDown() {
        // swiftlint:disable:next avoid_clear_test_state - These adapter tests mutate global SDK state.
        clearTestState()
        super.tearDown()
    }

    func testCaptureSession_whenStartedByHub_shouldRecordTypedSession() throws {
        // -- Arrange --
        let options = Options.noIntegrations()
        options.dsn = TestConstants.dsnForTestCase(type: Self.self, testName: name)
        options.releaseName = "1.0.0"
        let client = try XCTUnwrap(TestClient(options: options))
        let hub = SentryHubInternal(client: client, andScope: Scope())

        // -- Act --
        hub.startSession()

        // -- Assert --
        let session = try XCTUnwrap(client.captureSessionInvocations.first)
        XCTAssertEqual(client.captureSessionInvocations.count, 1)
        XCTAssertEqual(session.releaseName, options.releaseName)
    }

    func testCaptureEventWithScope_whenCapturedByHub_shouldRecordTypedValues() throws {
        // -- Arrange --
        let options = Options.noIntegrations()
        options.dsn = TestConstants.dsnForTestCase(type: Self.self, testName: name)
        let client = try XCTUnwrap(TestClient(options: options))
        let hub = SentryHubInternal(client: client, andScope: Scope())
        let event = Event()
        let scope = Scope()

        // -- Act --
        let eventId = hub.capture(event: event, scope: scope)

        // -- Assert --
        let invocation = try XCTUnwrap(client.captureEventWithScopeInvocations.first)
        XCTAssertEqual(eventId, event.eventId)
        XCTAssertIdentical(invocation.event, event)
        XCTAssertIdentical(invocation.scope, scope)
        XCTAssertTrue(invocation.additionalEnvelopeItems.isEmpty)
    }

    func testGetTelemetryProcessor_whenOverriddenBySubclass_shouldCallOverride() throws {
        // -- Arrange --
        final class ClientSubclass: TestClient {
            private(set) var getTelemetryProcessorCalled = false

            override func getTelemetryProcessor() -> SentryObjCTelemetryProcessor {
                getTelemetryProcessorCalled = true
                return super.getTelemetryProcessor()
            }
        }

        let options = Options.noIntegrations()
        options.dsn = TestConstants.dsnForTestCase(type: Self.self, testName: name)
        let client = try XCTUnwrap(ClientSubclass(options: options))

        // -- Act --
        _ = client.getTelemetryProcessor()

        // -- Assert --
        XCTAssertTrue(client.getTelemetryProcessorCalled)
    }
}
