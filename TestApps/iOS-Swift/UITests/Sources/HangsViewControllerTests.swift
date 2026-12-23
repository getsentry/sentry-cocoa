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
        let relaunchStartedAt = Date()
        relaunchPreservingHangData()
        flushEvents()

        let event = try await awaitHang()
        XCTAssertEqual(event.level, "fatal")
        XCTAssertEqual(event.exception?.type, "Fatal App Hang")
        XCTAssertEqual(event.exception?.value, "The app terminated while the main run loop was unresponsive.")
        XCTAssertEqual(event.exception?.mechanism?.handled, false)
        try assertCommonFields(event, during: triggeredAt...relaunchStartedAt)
    }

    @MainActor
    func testCheckoutHang_whenTerminatedBelowReportingThreshold_shouldNotEmitHang() async throws {
        // -- Arrange --
        // Keep the 250 ms profiling threshold and terminate after 2 seconds, before the 10-second reporting threshold.
        launchApp(env: ["--io.sentry.ui-test.hangs.reporting-threshold-ms": "10000"], activateBeforeLaunch: false)
        openHangs()

        // -- Act --
        app.buttons["io.sentry.ui-test.hangs.fatal.checkout"].tap()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))
        relaunchPreservingHangData()
        flushEvents()

        // -- Assert --
        try await assertNoHang()
        let sessions = try await receivedSessions()
        XCTAssertFalse(sessions.contains { $0.abnormalMechanism == "anr_foreground" })
    }

    @MainActor
    func testCatalogHang_whenSamplingDeadlinePrecedesRecovery_shouldReportDurationBeyondSamples() async throws {
        // -- Arrange --
        launchApp(env: ["--io.sentry.ui-test.hangs.profiling-max-duration-ms": "500"], activateBeforeLaunch: false)
        openHangs()

        // -- Act --
        let triggeredAt = Date()
        app.buttons["io.sentry.ui-test.hangs.non-fatal.catalog"].tap()
        flushEvents()

        // -- Assert --
        let event = try await awaitHang()
        try assertCommonFields(event, during: triggeredAt...Date())
        XCTAssertEqual(event.exception?.mechanism?.handled, true)
        let duration = try XCTUnwrap(event.exception?.mechanism?.data?.appHangDuration)
        XCTAssertGreaterThan(duration, 1, "The hang stays reportable after sampling stops")
        let samples = try XCTUnwrap(event.attachments.first { $0.type == "event.flamegraph" }?.attributedSampleCount)
        XCTAssertGreaterThan(samples, 0)
        // Sampling at 50 ms for 500 ms should yield about ten samples, not the full hang's worth.
        XCTAssertLessThanOrEqual(samples, 12)
    }

    @MainActor
    func testCheckoutHang_whenGlobalFilterDropsEvent_shouldKeepAbnormalSession() async throws {
        // -- Arrange --
        launchApp(activateBeforeLaunch: false)
        openHangs()

        // -- Act --
        app.buttons["io.sentry.ui-test.hangs.fatal.checkout"].tap()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))
        relaunchPreservingHangData(adding: ["--io.sentry.app-hangs.drop-events"])
        flushEvents()

        // -- Assert --
        try await assertNoHang()
        let sessions = try await receivedSessions()
        XCTAssertEqual(sessions.filter { $0.status == "abnormal" && $0.abnormalMechanism == "anr_foreground" }.count, 1)
    }

    @MainActor
    func testCatalogHang_whenProcessExitsBeforeEnqueue_shouldReportRecoveryOnRelaunch() async throws {
        // -- Arrange --
        let terminateBeforeEnqueue = "--io.sentry.ui-test.hangs.terminate-before-enqueue"
        launchApp(args: [terminateBeforeEnqueue], activateBeforeLaunch: false)
        openHangs()

        // -- Act --
        let triggeredAt = Date()
        app.buttons["io.sentry.ui-test.hangs.non-fatal.catalog"].tap()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))
        let relaunchStartedAt = Date()
        app.launchArguments.removeAll { $0 == terminateBeforeEnqueue }
        relaunchPreservingHangData()
        flushEvents()

        // -- Assert --
        let event = try await awaitHang()
        XCTAssertEqual(event.level, "error")
        XCTAssertEqual(event.exception?.mechanism?.handled, true)
        try assertCommonFields(event, during: triggeredAt...relaunchStartedAt)
        try await assertNoHang()
    }

    @MainActor
    func testHangs_whenRecoverySeparatesTwoEpisodes_shouldEmitDistinctOutcomes() async throws {
        // -- Arrange --
        launchApp(activateBeforeLaunch: false)
        openHangs()

        // -- Act and assert --
        let firstStartedAt = Date()
        app.buttons["io.sentry.ui-test.hangs.non-fatal.catalog"].tap()
        flushEvents()
        let recovered = try await awaitHang()
        XCTAssertEqual(recovered.exception?.mechanism?.handled, true)
        try assertCommonFields(recovered, during: firstStartedAt...Date())

        let secondStartedAt = Date()
        app.buttons["io.sentry.ui-test.hangs.fatal.checkout"].tap()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))
        let relaunchStartedAt = Date()
        relaunchPreservingHangData()
        flushEvents()
        let fatal = try await awaitHang()
        XCTAssertEqual(fatal.exception?.mechanism?.handled, false)
        try assertCommonFields(fatal, during: secondStartedAt...relaunchStartedAt)
        XCTAssertNotEqual(recovered.eventId, fatal.eventId)
        try await assertNoHang()
    }

    @MainActor
    private func awaitHang() async throws -> LocalEnvelopeReceiver.Event {
        try await awaitEvent(timeout: 5) { $0.mechanism == "AppHangV3" }
    }

    @MainActor
    private func assertNoHang(file: StaticString = #filePath, line: UInt = #line) async throws {
        do {
            let event = try await awaitEvent(timeout: 2) { $0.mechanism == "AppHangV3" }
            XCTFail("Unexpected hang event with level \(event.level ?? "unknown")", file: file, line: line)
        } catch is LocalEnvelopeReceiver.EventTimeout {
            // No hang was received after draining queued events on relaunch.
        }
    }

    private func relaunchPreservingHangData(adding args: [String] = []) {
        app.launchArguments.removeAll { $0 == SentrySDKOverrides.Special.wipeDataOnLaunch.rawValue }
        launchApp(args: args, env: [SentrySDKOverrides.Scope.environment.rawValue: "ui-tests-local-relaunch"], activateBeforeLaunch: false)
        openHangs()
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
        try assertHangTiming(event, handled: mechanism.handled)

        let attachment = try XCTUnwrap(event.attachments.first { $0.filename == "flamegraph.json" })
        XCTAssertEqual(attachment.type, "event.flamegraph")
        XCTAssertEqual(attachment.contentType, "application/json")
        XCTAssertGreaterThan(attachment.byteCount, 0)
    }

    private func assertHangTiming(_ event: LocalEnvelopeReceiver.Event, handled: Bool?) throws {
        let context = try XCTUnwrap(event.contexts?.appHang)
        let start = try XCTUnwrap(context.profilingStartedAt)
        XCTAssertLessThanOrEqual(context.runLoopIterationStartedAt, start)
        if handled == true {
            let end = try XCTUnwrap(context.profilingEndedAt)
            let recovery = try XCTUnwrap(context.hangRecoveryObservedAt)
            XCTAssertLessThanOrEqual(start, end)
            XCTAssertLessThanOrEqual(end, recovery)
            XCTAssertEqual(context.foregroundObservationEndedAt, recovery)
        } else {
            // SIGKILL interrupts sampling before the ten-second profiling deadline.
            XCTAssertNil(context.profilingEndedAt)
            XCTAssertNil(context.foregroundObservationEndedAt)
            XCTAssertNil(context.hangRecoveryObservedAt)
        }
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
