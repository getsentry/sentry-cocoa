@_spi(Private) import SentryTestUtils
#if SWIFT_PACKAGE && !SDK_V10
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import XCTest

final class SentryEventSourceOrchestratorTests: XCTestCase {

    func testWatchdogTerminationAwaitingMetricKit_shouldHoldWatchdogTerminationsForMetricKit() {
        // -- Act --
        let sut = SentryEventSourceOrchestrator.Rule.watchdogTerminationAwaitingMetricKit

        // -- Assert --
        XCTAssertEqual(sut.heldSource, .watchdogTermination)
        XCTAssertEqual(sut.awaitedSource, .metricKit)
        XCTAssertEqual(sut.holdDuration, 30)
    }

    func testWatchdogTerminationAwaitingMetricKit_whenMerging_shouldEnrichTheHeldEvent() throws {
        // -- Arrange --
        let sut = SentryEventSourceOrchestrator.Rule.watchdogTerminationAwaitingMetricKit
        let heldEvent = Event(level: .fatal)
        let exception = Exception(value: SentryWatchdogTerminationConstants.ExceptionValue, type: SentryWatchdogTerminationConstants.ExceptionType)
        exception.mechanism = Mechanism(type: SentryWatchdogTerminationConstants.MechanismType)
        heldEvent.exceptions = [exception]
        let held = SentryHeldFatalReport(runId: SentryCurrentRun.ID(rawValue: "run-1"), source: .watchdogTermination, event: heldEvent)
        let diagnosticEvent = Event(level: .error)
        diagnosticEvent.exceptions = [Exception(value: "value", type: "MXCrashDiagnostic")]
        let diagnostic = SentryEventSourceReport(source: .metricKit, kind: .diagnostic(attachments: [], runEnd: .crash(terminationReason: "Namespace SPRINGBOARD, Code 0x8badf00d")), runId: held.runId, event: diagnosticEvent)

        // -- Act --
        let merged = sut.merge(held, diagnostic, .crash(terminationReason: "Namespace SPRINGBOARD, Code 0x8badf00d"))

        // -- Assert --
        let mergedException = try XCTUnwrap(merged.exceptions?.first)
        XCTAssertEqual(mergedException.type, SentryWatchdogTerminationConstants.ExceptionType)
        XCTAssertEqual(mergedException.mechanism?.data?[SentryHeldFatalReportEnrichment.terminationReasonKey] as? String, "Namespace SPRINGBOARD, Code 0x8badf00d")
    }

    func testInit_shouldApplyNoRule() {
        // -- Act --
        let sut = SentryEventSourceOrchestrator()

        // -- Assert --
        XCTAssertNil(sut.rule(holding: .watchdogTermination))
        XCTAssertNil(sut.rule(holding: .watchdogTermination, awaiting: .metricKit))
    }

    func testRuleHolding_whenARuleHoldsTheSource_shouldReturnIt() throws {
        // -- Arrange --
        let sut = SentryEventSourceOrchestrator(rules: [givenRule(heldSource: .watchdogTermination, awaitedSource: .metricKit, holdDuration: 5)])

        // -- Act & Assert --
        XCTAssertEqual(try XCTUnwrap(sut.rule(holding: .watchdogTermination)).holdDuration, 5)
        XCTAssertNil(sut.rule(holding: .crashHandler))
        XCTAssertNil(sut.rule(holding: .metricKit), "The awaited source isn't held")
    }

    func testRuleHoldingAwaiting_whenARuleNamesBothSources_shouldReturnIt() throws {
        // -- Arrange --
        let sut = SentryEventSourceOrchestrator(rules: [givenRule(heldSource: .watchdogTermination, awaitedSource: .metricKit, holdDuration: 5)])

        // -- Act & Assert --
        XCTAssertEqual(try XCTUnwrap(sut.rule(holding: .watchdogTermination, awaiting: .metricKit)).holdDuration, 5)
        XCTAssertNil(sut.rule(holding: .watchdogTermination, awaiting: .crashHandler))
        XCTAssertNil(sut.rule(holding: .metricKit, awaiting: .watchdogTermination))
    }

    func testUse_shouldReplaceTheRulesAppliedBefore() throws {
        // -- Arrange --
        let sut = SentryEventSourceOrchestrator(rules: [givenRule(heldSource: .watchdogTermination, awaitedSource: .metricKit, holdDuration: 5)])

        // -- Act --
        sut.use([givenRule(heldSource: .crashHandler, awaitedSource: .metricKit, holdDuration: 7)])

        // -- Assert --
        XCTAssertNil(sut.rule(holding: .watchdogTermination))
        XCTAssertEqual(try XCTUnwrap(sut.rule(holding: .crashHandler)).holdDuration, 7)
    }

    #if os(iOS) || os(macOS) || os(visionOS)
    func testStart_whenCrashDiagnosticsAreEnabled_shouldHoldWatchdogTerminationsForMetricKit() throws {
        // -- Arrange --
        let options = Options()
        options.experimental.metrickit.enabledDiagnosticReports = [.crash]
        let sut = SentryEventSourceOrchestrator()

        // -- Act --
        sut.start(with: options)

        // -- Assert --
        XCTAssertEqual(try XCTUnwrap(sut.rule(holding: .watchdogTermination, awaiting: .metricKit)).holdDuration, 30)
    }

    func testStart_whenMemoryExceptionDiagnosticsAreEnabled_shouldHoldWatchdogTerminationsForMetricKit() {
        // -- Arrange --
        let options = Options()
        options.experimental.metrickit.enabledDiagnosticReports = [.memoryException]
        let sut = SentryEventSourceOrchestrator()

        // -- Act --
        sut.start(with: options)

        // -- Assert --
        XCTAssertNotNil(sut.rule(holding: .watchdogTermination, awaiting: .metricKit))
    }

    func testStart_whenOnlyOtherDiagnosticsAreEnabled_shouldApplyNoRule() {
        // -- Arrange --
        let options = Options()
        options.experimental.metrickit.enabledDiagnosticReports = [.hang, .cpuException, .diskWriteException, .appLaunch]
        let sut = SentryEventSourceOrchestrator()

        // -- Act --
        sut.start(with: options)

        // -- Assert --
        XCTAssertNil(sut.rule(holding: .watchdogTermination))
    }

    func testStart_whenOnlyMetricReportsAreEnabled_shouldApplyNoRule() {
        // -- Arrange --
        let options = Options()
        options.experimental.metrickit.enabledDiagnosticReports = []
        options.experimental.metrickit.enabledMetricReports = [.exitForegroundWatchdog]
        let sut = SentryEventSourceOrchestrator()

        // -- Act --
        sut.start(with: options)

        // -- Assert --
        XCTAssertNil(sut.rule(holding: .watchdogTermination))
    }

    #if !SDK_V10
    func testStart_whenOnlyEnableMetricKitIsSet_shouldApplyNoRule() {
        // -- Arrange --
        let options = Options()
        options.enableMetricKit = true
        let sut = SentryEventSourceOrchestrator()

        // -- Act --
        sut.start(with: options)

        // -- Assert --
        // enableMetricKit alone captures CPU, disk write and hang diagnostics, none of which says
        // how a run ended.
        XCTAssertNil(sut.rule(holding: .watchdogTermination))
    }
    #endif // !SDK_V10

    func testStart_whenStartedAgainWithoutTheDiagnostics_shouldStopHolding() {
        // -- Arrange --
        let options = Options()
        options.experimental.metrickit.enabledDiagnosticReports = [.crash]
        let sut = SentryEventSourceOrchestrator()
        sut.start(with: options)
        options.experimental.metrickit.enabledDiagnosticReports = []

        // -- Act --
        sut.start(with: options)

        // -- Assert --
        XCTAssertNil(sut.rule(holding: .watchdogTermination))
    }
    #endif // os(iOS) || os(macOS) || os(visionOS)

    func testStart_whenNoDiagnosticsAreEnabled_shouldApplyNoRule() {
        // -- Arrange --
        let options = Options()
        #if os(iOS) || os(macOS) || os(visionOS)
        options.experimental.metrickit.enabledDiagnosticReports = []
        #endif // os(iOS) || os(macOS) || os(visionOS)
        let sut = SentryEventSourceOrchestrator(rules: [givenRule(heldSource: .watchdogTermination, awaitedSource: .metricKit, holdDuration: 5)])

        // -- Act --
        sut.start(with: options)

        // -- Assert --
        XCTAssertNil(sut.rule(holding: .watchdogTermination))
    }

    // MARK: - Helpers

    private func givenRule(heldSource: SentryEventSource, awaitedSource: SentryEventSource, holdDuration: TimeInterval) -> SentryEventSourceOrchestrator.Rule {
        SentryEventSourceOrchestrator.Rule(heldSource: heldSource, awaitedSource: awaitedSource, holdDuration: holdDuration) { held, _, _ in held.event }
    }
}
