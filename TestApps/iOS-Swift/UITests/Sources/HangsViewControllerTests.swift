import SentrySampleShared
import XCTest

final class HangsViewControllerTests: BaseUITest {
    override var automaticallyLaunchAndTerminateApp: Bool { false }
    override var capturesSentryEnvelopes: Bool { true }

    @MainActor
    func testCatalogHang_whenNonFatal_shouldRecoverWithoutRestarting() async throws {
        // -- Arrange --
        launchApp(activateBeforeLaunch: false)
        openHangs()

        // -- Act --
        let triggeredAt = Date()
        app.buttons["io.sentry.ui-test.hangs.non-fatal.catalog"].tap()

        // -- Assert --
        XCTAssertTrue(app.buttons["io.sentry.ui-test.hangs.non-fatal.checkout"].isHittable)
        flushEvents()
        app.buttons["Extra"].tap()
        XCTAssertTrue(app.buttons["TOPVCBTN"].waitForExistence(timeout: 5))

        let event = try await awaitEvent(timeout: 5) { $0.mechanism == "AppHangV3" }
        XCTAssertEqual(event.level, "error")
        XCTAssertEqual(event.exception?.type, "App Hang")
        XCTAssertEqual(event.exception?.value, "The main run loop was unresponsive and recovered.")
        XCTAssertEqual(event.exception?.mechanism?.handled, true)
        try assertCommonFields(event, during: triggeredAt...Date())
    }

    @MainActor
    func testCheckoutHang_whenFatal_shouldTerminateAndAllowRelaunch() async throws {
        // -- Arrange --
        launchApp(activateBeforeLaunch: false)
        openHangs()

        // -- Act --
        let triggeredAt = Date()
        app.buttons["io.sentry.ui-test.hangs.fatal.checkout"].tap()

        // -- Assert --
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))
        app.launchArguments.removeAll { $0 == SentrySDKOverrides.Special.wipeDataOnLaunch.rawValue }
        let relaunchStartedAt = Date()
        launchApp(env: [SentrySDKOverrides.Scope.environment.rawValue: "ui-tests-local-relaunch"], activateBeforeLaunch: false)
        openHangs()
        flushEvents()

        let event = try await awaitEvent(timeout: 5) { $0.mechanism == "AppHangV3" }
        XCTAssertEqual(event.level, "fatal")
        XCTAssertEqual(event.exception?.type, "Fatal App Hang")
        XCTAssertEqual(event.exception?.value, "The app terminated while the main run loop was unresponsive.")
        XCTAssertEqual(event.exception?.mechanism?.handled, false)
        try assertCommonFields(event, during: triggeredAt...relaunchStartedAt)
    }

    private func assertCommonFields(_ event: LocalEnvelopeReceiver.Event, during episode: ClosedRange<Date>) throws {
        let eventID = try XCTUnwrap(event.eventId)
        XCTAssertEqual(eventID, event.envelopeEventId)
        let timestamp = try XCTUnwrap(event.timestamp)
        XCTAssertTrue(episode.contains(timestamp), "The event timestamp should belong to the run that hung")
        XCTAssertEqual(event.platform, "cocoa")
        XCTAssertEqual(event.environment, "ui-tests-local", "Use the original run's environment")
        XCTAssertNil(event.title)
        XCTAssertNil(event.message)
        XCTAssertNil(event.stacktrace)
        XCTAssertNil(event.threads)

        XCTAssertEqual(event.exceptions.count, 1)
        let exception = try XCTUnwrap(event.exception)
        XCTAssertNil(exception.stacktrace, "Relay derives the exception stack from the flame graph")
        XCTAssertNil(exception.threadId)
        let mechanism = try XCTUnwrap(exception.mechanism)
        XCTAssertEqual(mechanism.synthetic, true)
        let duration = try XCTUnwrap(mechanism.data?.appHangDuration)
        XCTAssertGreaterThan(duration, 0)
        XCTAssertLessThanOrEqual(duration, episode.upperBound.timeIntervalSince(episode.lowerBound), "Hang duration is measured in seconds")

        let attachment = try XCTUnwrap(event.attachments.first { $0.filename == "flamegraph.json" })
        XCTAssertEqual(attachment.type, "event.flamegraph")
        XCTAssertEqual(attachment.contentType, "application/json")
        XCTAssertGreaterThan(attachment.byteCount, 0)
    }

    private func openHangs() {
        app.buttons["More"].tap()
        let hangs = app.staticTexts["Hangs"]
        XCTAssertTrue(hangs.waitForExistence(timeout: 5))
        hangs.tap()
    }

    private func flushEvents() {
        let flush = app.buttons["io.sentry.ui-test.hangs.flush"]
        XCTAssertTrue(flush.waitForExistence(timeout: 5))
        flush.tap()
        let status = app.staticTexts["io.sentry.ui-test.hangs.flush-status"]
        let completed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Flushed"), object: status)
        XCTAssertEqual(XCTWaiter.wait(for: [completed], timeout: 10), .completed)
    }
}
