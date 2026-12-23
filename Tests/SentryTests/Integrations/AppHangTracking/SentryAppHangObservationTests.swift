#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import XCTest

final class SentryAppHangObservationTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    func testObserve_whenNoOngoingDelayWasObserved_shouldIgnoreRecovery() {
        // -- Arrange --
        var observation = SentryAppHangObservation(profilingThreshold: .milliseconds(250), reportingThreshold: .seconds(1))

        // -- Act --
        let recovered = observation.observe(.init(duration: 2, isOngoing: false, observedAt: start.addingTimeInterval(2)))

        // -- Assert --
        XCTAssertNil(recovered)
    }

    func testObserve_whenProfilingThresholdReached_shouldNotMakeDelayReportable() throws {
        // -- Arrange --
        var observation = SentryAppHangObservation(profilingThreshold: .milliseconds(250), reportingThreshold: .seconds(1))

        // -- Act --
        let belowThreshold = observation.observe(.init(duration: 0.24, isOngoing: true, observedAt: start.addingTimeInterval(0.24)))
        let sampling = try XCTUnwrap(observation.observe(.init(duration: 0.25, isOngoing: true, observedAt: start.addingTimeInterval(0.25))))
        let recovered = try XCTUnwrap(observation.observe(.init(duration: 0.9, isOngoing: false, observedAt: start.addingTimeInterval(0.9))))

        // -- Assert --
        XCTAssertNil(belowThreshold)
        XCTAssertTrue(sampling.isSamplingEligible)
        XCTAssertFalse(sampling.isReportingEligible)
        XCTAssertEqual(sampling.episode.outcome, .ongoing)
        XCTAssertEqual(recovered.episode.outcome, .recovered)
        XCTAssertFalse(recovered.isReportingEligible)
    }

    func testObserve_whenReportingThresholdReached_shouldUpdateEligibilityAndTrackRecovery() throws {
        // -- Arrange --
        var observation = SentryAppHangObservation(profilingThreshold: .milliseconds(250), reportingThreshold: .seconds(1))
        let sampling = try XCTUnwrap(observation.observe(.init(duration: 0.25, isOngoing: true, observedAt: start.addingTimeInterval(0.25))))

        // -- Act --
        let reportable = try XCTUnwrap(observation.observe(.init(duration: 1, isOngoing: true, observedAt: start.addingTimeInterval(1))))
        let steady = observation.observe(.init(duration: 1.1, isOngoing: true, observedAt: start.addingTimeInterval(1.1)))
        // Recovery can be observed after the run loop has already returned to waiting.
        let recovered = try XCTUnwrap(observation.observe(.init(duration: 1.2, isOngoing: false, observedAt: start.addingTimeInterval(1.5))))

        // -- Assert --
        XCTAssertEqual(reportable.episode.id, sampling.episode.id)
        XCTAssertNil(reportable.episode.foregroundObservationEndedAt)
        XCTAssertEqual(recovered.episode.id, sampling.episode.id)
        XCTAssertEqual(recovered.episode.startedAt, start)
        XCTAssertEqual(recovered.episode.observedAt, start.addingTimeInterval(1.5))
        XCTAssertEqual(recovered.episode.foregroundObservationEndedAt, start.addingTimeInterval(1.5))
        XCTAssertNil(recovered.episode.backgroundedAt)
        XCTAssertTrue(reportable.isSamplingEligible)
        XCTAssertTrue(reportable.isReportingEligible)
        XCTAssertEqual(reportable.episode.outcome, .ongoing)
        XCTAssertNil(steady)
        XCTAssertEqual(recovered.episode.outcome, .recovered)
        XCTAssertEqual(recovered.episode.duration, .seconds(1.2))
        XCTAssertTrue(recovered.isReportingEligible)
        XCTAssertNil(observation.interrupt(at: start.addingTimeInterval(1.5)))
    }

    func testObserve_whenReportingThresholdWasReached_shouldKeepRecoveryReportable() throws {
        // -- Arrange --
        var observation = SentryAppHangObservation(profilingThreshold: .milliseconds(250), reportingThreshold: .seconds(1))
        let reportable = try XCTUnwrap(observation.observe(.init(duration: 1, isOngoing: true, observedAt: start.addingTimeInterval(1))))
        XCTAssertTrue(reportable.isReportingEligible)

        // -- Act --
        let recovered = try XCTUnwrap(observation.observe(.init(duration: 1.0.nextDown, isOngoing: false, observedAt: start.addingTimeInterval(1))))

        // -- Assert --
        XCTAssertEqual(recovered.episode.outcome, .recovered)
        XCTAssertTrue(recovered.isReportingEligible)
    }

    func testObserve_whenRecoveryReachesReportingThreshold_shouldNotStartSamplingRetroactively() throws {
        // -- Arrange --
        var observation = SentryAppHangObservation(profilingThreshold: .seconds(1), reportingThreshold: .milliseconds(250))
        _ = observation.observe(.init(duration: 0.2, isOngoing: true, observedAt: start.addingTimeInterval(0.2)))

        // -- Act --
        let recovered = try XCTUnwrap(observation.observe(.init(duration: 0.25, isOngoing: false, observedAt: start.addingTimeInterval(0.25))))

        // -- Assert --
        XCTAssertTrue(recovered.isReportingEligible)
        XCTAssertFalse(recovered.isSamplingEligible)
        XCTAssertEqual(recovered.episode.outcome, .recovered)
    }

    func testPause_whenReportableDelayBackgrounds_shouldRetainOnlyForegroundDurationUntilRecovery() throws {
        // -- Arrange --
        var observation = SentryAppHangObservation(profilingThreshold: .milliseconds(250), reportingThreshold: .seconds(1))
        let ongoing = try XCTUnwrap(observation.observe(.init(duration: 1.25, isOngoing: true, observedAt: start.addingTimeInterval(1.25))))

        // -- Act --
        let deactivation = observation.pause(backgrounded: false, at: start.addingTimeInterval(1.25))
        let background = observation.pause(backgrounded: true, at: start.addingTimeInterval(1.5))
        let suspended = observation.observe(.init(duration: 9, isOngoing: true, observedAt: start.addingTimeInterval(9)))
        let recovery = observation.observe(.init(duration: 10, isOngoing: false, observedAt: start.addingTimeInterval(10)))

        // -- Assert --
        XCTAssertTrue(deactivation.retained)
        XCTAssertEqual(deactivation.update?.episode.outcome, .paused)
        XCTAssertTrue(background.retained)
        XCTAssertEqual(background.update?.episode.outcome, .backgrounded)
        XCTAssertNil(suspended)
        XCTAssertEqual(recovery?.episode.id, ongoing.episode.id)
        XCTAssertEqual(recovery?.episode.outcome, .recovered)
        XCTAssertEqual(recovery?.episode.duration, .seconds(1.25))
        XCTAssertEqual(recovery?.episode.startedAt, start)
        XCTAssertEqual(recovery?.episode.foregroundObservationEndedAt, start.addingTimeInterval(1.25))
        XCTAssertEqual(recovery?.episode.backgroundedAt, start.addingTimeInterval(1.5))
        XCTAssertEqual(recovery?.episode.observedAt, start.addingTimeInterval(10))
    }

    func testInterrupt_whenDelayOngoing_shouldRetainLastActiveDurationWithoutInferringRecovery() throws {
        // -- Arrange --
        var observation = SentryAppHangObservation(profilingThreshold: .milliseconds(250), reportingThreshold: .seconds(1))
        _ = observation.observe(.init(duration: 1.1, isOngoing: true, observedAt: start.addingTimeInterval(1.1)))
        _ = observation.observe(.init(duration: 1.2, isOngoing: true, observedAt: start.addingTimeInterval(1.2)))

        // -- Act --
        let interrupted = try XCTUnwrap(observation.interrupt(at: start.addingTimeInterval(2)))
        let staleRecovery = observation.observe(.init(duration: 30, isOngoing: false, observedAt: start.addingTimeInterval(30)))

        // -- Assert --
        XCTAssertEqual(interrupted.episode.outcome, .interrupted)
        XCTAssertEqual(interrupted.episode.duration, .seconds(1.2))
        XCTAssertEqual(interrupted.episode.foregroundObservationEndedAt, start.addingTimeInterval(2))
        XCTAssertTrue(interrupted.isReportingEligible)
        XCTAssertNil(staleRecovery)
        XCTAssertNil(observation.interrupt(at: start.addingTimeInterval(2)))
    }
}
