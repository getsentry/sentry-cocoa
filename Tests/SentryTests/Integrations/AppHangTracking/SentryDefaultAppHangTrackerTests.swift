@_spi(Private) import SentryTestUtils
#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
import UIKit
#endif
import XCTest

final class SentryDefaultAppHangTrackerTests: XCTestCase {

    func testRemoveObserver_whenRemovingEpisodeObserver_shouldLogWhetherItInterruptedAnEpisode() throws {
        // -- Arrange --
        let oldDebug = SentrySDKLog.isDebug
        let oldLevel = SentrySDKLog.diagnosticLevel
        let oldOutput = SentrySDKLog.getLogOutput()
        defer {
            SentrySDKLog._configure(oldDebug, diagnosticLevel: oldLevel)
            SentrySDKLog.setOutput(oldOutput)
        }
        let logOutput = TestLogOutput(logsToConsole: false, thread: Thread.current)
        SentrySDKLog.setLogOutput(logOutput)
        SentrySDKLog._configure(true, diagnosticLevel: .debug)
        let dependencies = try TrackerDependencies()
        let delayTracker = dependencies.delayTracker
        let sut = dependencies.appHangTracker
        let eligible = try XCTUnwrap(sut.addObserver(onDiagnostic: { _, _ in }) { _, _ in })
        delayTracker.simulateDelay(duration: 0.5, ongoing: true)

        // -- Act --
        sut.removeObserver(token: eligible)
        let belowThreshold = try XCTUnwrap(sut.addObserver(onDiagnostic: { _, _ in }) { _, _ in })
        delayTracker.simulateDelay(duration: 0.1, ongoing: true)
        sut.removeObserver(token: belowThreshold)

        // -- Assert --
        let messages = logOutput.loggedMessages
        XCTAssertEqual(messages.filter { $0.contains("interrupted an ongoing 0.5s episode") }.count, 1)
        XCTAssertEqual(messages.filter { $0.contains("no eligible episode to interrupt") }.count, 1)
    }

    func testRemoveObserver_whenOngoingCallbackIsInFlight_shouldDeliverInterruptionLast() throws {
        // -- Arrange --
        let dependencies = try TrackerDependencies()
        let delayTracker = dependencies.delayTracker
        let sut = dependencies.appHangTracker
        let callbackStarted = expectation(description: "Ongoing callback started")
        let pollingFinished = expectation(description: "Polling callback returned")
        let resumeCallback = DispatchSemaphore(value: 0)
        let outcomes = Invocations<SentryAppHangEpisode.Outcome>()
        let token = try XCTUnwrap(sut.addObserver(onDiagnostic: { _, _ in }) { _, episode in
            if episode.outcome == .ongoing {
                callbackStarted.fulfill()
                _ = resumeCallback.wait(timeout: .now() + 5)
            }
            outcomes.record(episode.outcome)
        })
        let handler = try XCTUnwrap(delayTracker.snapshotHandlers().first)
        DispatchQueue.global().async {
            handler(.init(duration: 1, isOngoing: true, observedAt: TestCurrentDateProvider.defaultStartingDate))
            pollingFinished.fulfill()
        }
        wait(for: [callbackStarted], timeout: 2)

        // -- Act --
        sut.removeObserver(token: token)
        resumeCallback.signal()
        wait(for: [pollingFinished], timeout: 2)

        // -- Assert --
        XCTAssertEqual(outcomes.invocations, [.ongoing, .interrupted])
    }

    func testAddObserver_whenOldCallbackRunsAfterRestart_shouldIgnoreItsDelay() throws {
        // -- Arrange --
        let dependencies = try TrackerDependencies()
        let delayTracker = dependencies.delayTracker
        let sut = dependencies.appHangTracker
        let first = try XCTUnwrap(sut.addObserver(onDiagnostic: { _, _ in }) { _, _ in })
        let oldHandler = try XCTUnwrap(delayTracker.snapshotHandlers().first)
        delayTracker.simulateDelay(duration: 0.5, ongoing: true)
        sut.removeObserver(token: first)
        let callbacks = Invocations<SentryAppHangEpisode>()
        let second = try XCTUnwrap(sut.addObserver(onDiagnostic: { _, _ in }) { _, episode in callbacks.record(episode) })
        defer { sut.removeObserver(token: second) }

        // -- Act --
        oldHandler(.init(duration: 2, isOngoing: true, observedAt: TestCurrentDateProvider.defaultStartingDate))
        oldHandler(.init(duration: 3, isOngoing: false, observedAt: TestCurrentDateProvider.defaultStartingDate))
        delayTracker.simulateDelay(duration: 0.5, ongoing: true)
        delayTracker.simulateDelay(duration: 0.6, ongoing: false)

        // -- Assert --
        XCTAssertEqual(callbacks.invocations.map(\.duration), [.seconds(0.5), .seconds(0.6)])
        XCTAssertEqual(callbacks.invocations.map(\.outcome), [.ongoing, .recovered])
    }

    func testAddObserver_whenObserversShareDelay_shouldUseTheSameMeasurementTime() throws {
        // -- Arrange --
        let dependencies = try TrackerDependencies()
        let delayTracker = dependencies.delayTracker
        let sut = dependencies.appHangTracker
        let clock = dependencies.clock
        clock.driftTimeForEveryRead = true
        let observations = Invocations<SentryAppHangEpisode>()
        let diagnostics = Invocations<SentryAppHangProfiler.Diagnostic>()
        let onDiagnostic: SentryAppHangProfiler.Completion = { _, graph in diagnostics.record(graph) }
        let first = try XCTUnwrap(sut.addObserver(onDiagnostic: onDiagnostic) { _, episode in observations.record(episode) })
        let second = try XCTUnwrap(sut.addObserver(onDiagnostic: onDiagnostic) { _, episode in observations.record(episode) })
        defer {
            sut.removeObserver(token: first)
            sut.removeObserver(token: second)
        }

        let ongoingAt = TestCurrentDateProvider.defaultStartingDate.addingTimeInterval(1)
        let recoveredAt = ongoingAt.addingTimeInterval(0.5)

        // -- Act --
        delayTracker.simulateDelay(duration: 1, ongoing: true, observedAt: ongoingAt)
        delayTracker.simulateDelay(duration: 1.5, ongoing: false, observedAt: recoveredAt)

        // -- Assert --
        XCTAssertEqual(observations.invocations.map(\.observedAt), [ongoingAt, ongoingAt, recoveredAt, recoveredAt])
        XCTAssertEqual(Set(observations.invocations.map(\.id)).count, 1)
        XCTAssertEqual(dependencies.profilerQueue.dispatchAfterWorkItemInvocations.count, 1)
        XCTAssertEqual(diagnostics.count, 2)
        for diagnostic in diagnostics.invocations {
            XCTAssertEqual(try diagnostic.get().nodes.map(\.sampleCount), [1])
        }
    }

    func testRemoveObserver_whenAnotherObserverRemains_shouldContinueSamplingTheSameHang() throws {
        // -- Arrange --
        let dependencies = try TrackerDependencies()
        let tracker = dependencies.appHangTracker
        let first = try XCTUnwrap(tracker.addObserver(onDiagnostic: { _, _ in
            XCTFail("Removed observer received a diagnostic")
        }) { _, _ in })
        let diagnostics = Invocations<SentryAppHangProfiler.Diagnostic>()
        let updates = Invocations<SentryAppHangEpisode>()
        let second = try XCTUnwrap(tracker.addObserver(onDiagnostic: { _, result in
            diagnostics.record(result)
        }) { _, episode in updates.record(episode) })
        defer { tracker.removeObserver(token: second) }
        dependencies.delayTracker.simulateDelay(duration: 1, ongoing: true)

        // -- Act --
        tracker.removeObserver(token: first)
        dependencies.profilerQueue.invokeLastDispatchAfterWorkItem()
        dependencies.delayTracker.simulateDelay(duration: 1.5, ongoing: false)

        // -- Assert --
        XCTAssertEqual(updates.invocations.map(\.outcome), [.ongoing, .recovered])
        XCTAssertEqual(Set(updates.invocations.map(\.id)).count, 1)
        XCTAssertEqual(diagnostics.count, 1)
        XCTAssertEqual(try XCTUnwrap(diagnostics.first).get().nodes.map(\.sampleCount), [2])
    }

    func testAddObserver_whenDelayCrossesBothThresholds_shouldNotifyOnlyOnTransitions() throws {
        // -- Arrange --
        let dependencies = try TrackerDependencies()
        let delayTracker = dependencies.delayTracker
        let sut = dependencies.appHangTracker
        let clock = dependencies.clock
        let callbacks = Invocations<SentryAppHangEpisode>()
        let token = try XCTUnwrap(sut.addObserver(onDiagnostic: { _, _ in }) { _, episode in callbacks.record(episode) })

        // -- Act --
        delayTracker.simulateDelay(duration: 0.2, ongoing: true)
        let samplingAt = clock.date()
        delayTracker.simulateDelay(duration: 0.25, ongoing: true, observedAt: samplingAt)
        delayTracker.simulateDelay(duration: 0.5, ongoing: true)
        clock.advance(by: 0.75)
        let reportableAt = clock.date()
        delayTracker.simulateDelay(duration: 1, ongoing: true, observedAt: reportableAt)
        delayTracker.simulateDelay(duration: 1.1, ongoing: true)
        clock.advance(by: 0.25)
        sut.removeObserver(token: token)
        delayTracker.simulateDelay(duration: 1.2, ongoing: false)

        // -- Assert --
        let episodes = callbacks.invocations
        XCTAssertEqual(episodes.map(\.duration), [.milliseconds(250), .seconds(1), .seconds(1.1)])
        XCTAssertEqual(episodes.map(\.outcome), [.ongoing, .ongoing, .interrupted])
        XCTAssertEqual(episodes.map(\.observedAt), [samplingAt, reportableAt, clock.date()])
        XCTAssertEqual(Set(episodes.map(\.id)).count, 1)
    }

    func testAddObserver_whenDelayExceedsThreshold_shouldNotifyObserver() throws {
        // -- Arrange --
        let delayTracker = MockSentryRunLoopDelayTracker()
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker, options: SentryHangOptions(), dependencies: SentryDependencyContainer.sharedInstance())
        let callbacks = Invocations<SentryAppHang>()
        let token = sut.addObserver(threshold: 0.25) { hang in
            callbacks.record(hang)
        }
        defer { sut.removeObserver(token: token) }

        // -- Act --
        delayTracker.simulateDelay(duration: 0.3, ongoing: true)

        // -- Assert --
        let hang = try XCTUnwrap(callbacks.first)
        XCTAssertEqual(hang.duration, 0.3)
        XCTAssertEqual(hang.state, .started)

        // Assert no additional invocations
        XCTAssertEqual(callbacks.count, 1)
    }

    func testAddObserver_whenDelayBelowThreshold_shouldNotNotifyObserver() {
        // -- Arrange --
        let delayTracker = MockSentryRunLoopDelayTracker()
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker, options: SentryHangOptions(), dependencies: SentryDependencyContainer.sharedInstance())
        let callbacks = Invocations<SentryAppHang>()
        let token = sut.addObserver(threshold: 0.25) { hang in
            callbacks.record(hang)
        }
        defer { sut.removeObserver(token: token) }

        // -- Act --
        delayTracker.simulateDelay(duration: 0.2, ongoing: true)

        // -- Assert --
        XCTAssertTrue(callbacks.isEmpty)
    }

    func testAddObserver_whenDelayExactlyAtThreshold_shouldNotNotifyObserver() {
        // -- Arrange --
        let delayTracker = MockSentryRunLoopDelayTracker()
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker, options: SentryHangOptions(), dependencies: SentryDependencyContainer.sharedInstance())
        let callbacks = Invocations<SentryAppHang>()
        let token = sut.addObserver(threshold: 0.25) { hang in
            callbacks.record(hang)
        }
        defer { sut.removeObserver(token: token) }

        // -- Act --
        delayTracker.simulateDelay(duration: 0.25, ongoing: true)

        // -- Assert --
        XCTAssertTrue(callbacks.isEmpty)
    }

    func testAddObserver_whenMultipleOngoingDelays_shouldNotifyOnlyAtTheStartOfTheHang() throws {
        // -- Arrange --
        let delayTracker = MockSentryRunLoopDelayTracker()
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker, options: SentryHangOptions(), dependencies: SentryDependencyContainer.sharedInstance())
        let callbacks = Invocations<SentryAppHang>()
        let token = sut.addObserver(threshold: 0.25) { hang in
            callbacks.record(hang)
        }
        defer { sut.removeObserver(token: token) }

        // -- Act --
        delayTracker.simulateDelay(duration: 0.3, ongoing: true)
        delayTracker.simulateDelay(duration: 0.5, ongoing: true)
        delayTracker.simulateDelay(duration: 1.0, ongoing: true)

        // -- Assert --
        let hang = try XCTUnwrap(callbacks.first)
        XCTAssertEqual(hang.state, .started)
        XCTAssertEqual(hang.duration, 0.3)

        // Assert no additional invocations
        XCTAssertEqual(callbacks.count, 1)
    }

    func testAddObserver_whenHangEndsAfterThresholdCrossed_shouldNotifyWithFinalDuration() throws {
        // -- Arrange --
        let delayTracker = MockSentryRunLoopDelayTracker()
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker, options: SentryHangOptions(), dependencies: SentryDependencyContainer.sharedInstance())
        let callbacks = Invocations<SentryAppHang>()
        let token = sut.addObserver(threshold: 0.25) { hang in
            callbacks.record(hang)
        }
        defer { sut.removeObserver(token: token) }

        // -- Act --
        delayTracker.simulateDelay(duration: 0.5, ongoing: true)
        delayTracker.simulateDelay(duration: 1.0, ongoing: false)

        // -- Assert --
        let beginInvocation = try XCTUnwrap(callbacks.get(0))
        XCTAssertEqual(beginInvocation.state, .started)
        XCTAssertEqual(beginInvocation.duration, 0.5)

        let endInvocation = try XCTUnwrap(callbacks.get(1))
        XCTAssertEqual(endInvocation.state, .ended)
        XCTAssertEqual(endInvocation.duration, 1.0)

        // Assert no additional invocations
        XCTAssertEqual(callbacks.count, 2)
    }

    func testAddObserver_whenHangEndsWithoutCrossingThreshold_shouldNotNotify() {
        // -- Arrange --
        let delayTracker = MockSentryRunLoopDelayTracker()
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker, options: SentryHangOptions(), dependencies: SentryDependencyContainer.sharedInstance())
        let callbacks = Invocations<SentryAppHang>()
        let token = sut.addObserver(threshold: 2.0) { hang in
            callbacks.record(hang)
        }
        defer { sut.removeObserver(token: token) }

        // -- Act --
        delayTracker.simulateDelay(duration: 0.5, ongoing: true)
        delayTracker.simulateDelay(duration: 1.0, ongoing: false)

        // -- Assert --
        XCTAssertTrue(callbacks.isEmpty)
    }

    func testAddObserver_whenTwoObserversWithDifferentThresholds_shouldNotifyIndependently() throws {
        // -- Arrange --
        let delayTracker = MockSentryRunLoopDelayTracker()
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker, options: SentryHangOptions(), dependencies: SentryDependencyContainer.sharedInstance())
        let lowCallbacks = Invocations<SentryAppHang>()
        let highCallbacks = Invocations<SentryAppHang>()
        let token1 = sut.addObserver(threshold: 0.25) { hang in
            lowCallbacks.record(hang)
        }
        let token2 = sut.addObserver(threshold: 2.0) { hang in
            highCallbacks.record(hang)
        }
        defer { sut.removeObserver(token: token1) }
        defer { sut.removeObserver(token: token2) }

        // -- Act --
        delayTracker.simulateDelay(duration: 0.5, ongoing: true)

        // -- Assert --
        XCTAssertEqual(lowCallbacks.count, 1)
        let lowHang = try XCTUnwrap(lowCallbacks.first)
        XCTAssertEqual(lowHang.duration, 0.5)
        XCTAssertEqual(lowHang.state, .started)
        XCTAssertTrue(highCallbacks.isEmpty)

        // -- Act --
        delayTracker.simulateDelay(duration: 3.0, ongoing: true)

        // -- Assert --
        XCTAssertEqual(highCallbacks.count, 1)
        let highHang = try XCTUnwrap(highCallbacks.first)
        XCTAssertEqual(highHang.duration, 3.0)
        XCTAssertEqual(highHang.state, .started)
    }

    func testAddObserver_whenConsecutiveHangs_shouldResetAndNotifyAgain() throws {
        // -- Arrange --
        let delayTracker = MockSentryRunLoopDelayTracker()
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker, options: SentryHangOptions(), dependencies: SentryDependencyContainer.sharedInstance())
        let callbacks = Invocations<SentryAppHang>()
        let token = sut.addObserver(threshold: 0.25) { hang in
            callbacks.record(hang)
        }
        defer { sut.removeObserver(token: token) }

        // -- Act --
        delayTracker.simulateDelay(duration: 0.5, ongoing: true)
        delayTracker.simulateDelay(duration: 0.8, ongoing: false)

        // -- Assert --
        XCTAssertEqual(callbacks.count, 2)

        let firstStarted = try XCTUnwrap(callbacks.get(0))
        XCTAssertEqual(firstStarted.state, .started)
        XCTAssertEqual(firstStarted.duration, 0.5)

        let firstEnd = try XCTUnwrap(callbacks.get(1))
        XCTAssertEqual(firstEnd.state, .ended)
        XCTAssertEqual(firstEnd.duration, 0.8)

        // -- Act --
        delayTracker.simulateDelay(duration: 0.5, ongoing: true)
        delayTracker.simulateDelay(duration: 1.0, ongoing: false)

        // -- Assert --
        XCTAssertEqual(callbacks.count, 4)

        let secondStart = try XCTUnwrap(callbacks.get(2))
        XCTAssertEqual(secondStart.state, .started)
        XCTAssertEqual(secondStart.duration, 0.5)

        let secondEnd = try XCTUnwrap(callbacks.get(3))
        XCTAssertEqual(secondEnd.state, .ended)
        XCTAssertEqual(secondEnd.duration, 1.0)
    }

    func testRemoveObserver_whenDelayOccurs_shouldNotNotify() {
        // -- Arrange --
        let delayTracker = MockSentryRunLoopDelayTracker()
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker, options: SentryHangOptions(), dependencies: SentryDependencyContainer.sharedInstance())
        let callbacks = Invocations<SentryAppHang>()
        let token = sut.addObserver(threshold: 0.25) { hang in
            callbacks.record(hang)
        }

        // -- Act --
        sut.removeObserver(token: token)
        delayTracker.simulateDelay(duration: 1.0, ongoing: true)

        // -- Assert --
        XCTAssertTrue(callbacks.isEmpty)
    }

    func testRemoveObserver_whenRemovedMidHang_shouldNotReceiveEnded() throws {
        // -- Arrange --
        let delayTracker = MockSentryRunLoopDelayTracker()
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker, options: SentryHangOptions(), dependencies: SentryDependencyContainer.sharedInstance())
        let removedCallbacks = Invocations<SentryAppHang>()
        let remainingCallbacks = Invocations<SentryAppHang>()
        let tokenToRemove = sut.addObserver(threshold: 0.25) { hang in
            removedCallbacks.record(hang)
        }
        let tokenToKeep = sut.addObserver(threshold: 0.25) { hang in
            remainingCallbacks.record(hang)
        }
        defer { sut.removeObserver(token: tokenToKeep) }

        // -- Act --
        delayTracker.simulateDelay(duration: 0.5, ongoing: true)
        sut.removeObserver(token: tokenToRemove)
        delayTracker.simulateDelay(duration: 1.0, ongoing: false)

        // -- Assert --
        let removedHang = try XCTUnwrap(removedCallbacks.first)
        XCTAssertEqual(removedHang.state, .started)
        XCTAssertEqual(removedHang.duration, 0.5)

        let remainingStartHang = try XCTUnwrap(remainingCallbacks.get(0))
        XCTAssertEqual(remainingStartHang.state, .started)
        XCTAssertEqual(remainingStartHang.duration, 0.5)

        let remainingEndHang = try XCTUnwrap(remainingCallbacks.get(1))
        XCTAssertEqual(remainingEndHang.state, .ended)
        XCTAssertEqual(remainingEndHang.duration, 1.0)

        // Assert no additional invocations
        XCTAssertEqual(removedCallbacks.count, 1, "Removed observer should only have received .started")
        XCTAssertEqual(remainingCallbacks.count, 2)
    }

    func testAddObserver_whenAddedMidHang_shouldReceiveStartedOnNextTick() throws {
        // -- Arrange --
        let delayTracker = MockSentryRunLoopDelayTracker()
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker, options: SentryHangOptions(), dependencies: SentryDependencyContainer.sharedInstance())
        let existingCallbacks = Invocations<SentryAppHang>()
        let lateCallbacks = Invocations<SentryAppHang>()
        let token1 = sut.addObserver(threshold: 0.25) { hang in
            existingCallbacks.record(hang)
        }
        defer { sut.removeObserver(token: token1) }

        // -- Act --
        delayTracker.simulateDelay(duration: 0.5, ongoing: true)

        let token2 = sut.addObserver(threshold: 0.25) { hang in
            lateCallbacks.record(hang)
        }
        defer { sut.removeObserver(token: token2) }
        delayTracker.simulateDelay(duration: 0.8, ongoing: true)

        // -- Assert --
        let existingHang = try XCTUnwrap(existingCallbacks.first)
        XCTAssertEqual(existingHang.duration, 0.5)

        let lateHang = try XCTUnwrap(lateCallbacks.first)
        XCTAssertEqual(lateHang.duration, 0.8)
        XCTAssertEqual(lateHang.state, .started)

        // Assert no additional invocations
        XCTAssertEqual(existingCallbacks.count, 1, "Existing observer should not be notified again")
        XCTAssertEqual(lateCallbacks.count, 1)
    }

    func testRemoveObserver_whenRemovedAndReaddedDuringHang_shouldReceiveFreshStarted() throws {
        // -- Arrange --
        let delayTracker = MockSentryRunLoopDelayTracker()
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker, options: SentryHangOptions(), dependencies: SentryDependencyContainer.sharedInstance())
        let callbacks = Invocations<SentryAppHang>()
        let keepAliveCallbacks = Invocations<SentryAppHang>()
        let tokenKeepAlive = sut.addObserver(threshold: 2.0) { hang in
            keepAliveCallbacks.record(hang)
        }
        defer { sut.removeObserver(token: tokenKeepAlive) }
        let token1 = sut.addObserver(threshold: 0.25) { hang in
            callbacks.record(hang)
        }

        // -- Act --
        delayTracker.simulateDelay(duration: 0.5, ongoing: true)
        sut.removeObserver(token: token1)

        let token2 = sut.addObserver(threshold: 0.25) { hang in
            callbacks.record(hang)
        }
        defer { sut.removeObserver(token: token2) }
        delayTracker.simulateDelay(duration: 0.8, ongoing: true)

        // -- Assert --
        XCTAssertEqual(callbacks.count, 2, "Should have two .started invocations")

        let first = try XCTUnwrap(callbacks.get(0))
        XCTAssertEqual(first.state, .started)
        XCTAssertEqual(first.duration, 0.5)

        let second = try XCTUnwrap(callbacks.get(1))
        XCTAssertEqual(second.state, .started)
        XCTAssertEqual(second.duration, 0.8, "Re-added observer sees the later duration")
    }

    func testRemoveObserver_whenTokenAlreadyRemoved_shouldBeNoOp() {
        // -- Arrange --
        let delayTracker = MockSentryRunLoopDelayTracker()
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker, options: SentryHangOptions(), dependencies: SentryDependencyContainer.sharedInstance())
        let token = sut.addObserver(threshold: 0.25) { _ in }

        // -- Act & Assert --
        sut.removeObserver(token: token)
        sut.removeObserver(token: token)
    }

    // MARK: - Critical section tests

    func testHandler_whenCallingAddObserver_shouldNotDeadlock() throws {
        // Proves handlers are invoked outside the observers lock.
        // If they ran inside the lock, addObserver would re-enter the
        // non-reentrant os_unfair_lock and trap.

        // -- Arrange --
        let delayTracker = MockSentryRunLoopDelayTracker()
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker, options: SentryHangOptions(), dependencies: SentryDependencyContainer.sharedInstance())
        let innerCallbacks = Invocations<SentryAppHang>()
        var innerToken: SentryAppHangTrackerObserverToken?

        let outerToken = sut.addObserver(threshold: 0.25) { [weak sut] hang in
            guard let sut, hang.state == .started else { return }
            innerToken = sut.addObserver(threshold: 0.25) { innerHang in
                innerCallbacks.record(innerHang)
            }
        }

        // -- Act --
        delayTracker.simulateDelay(duration: 0.5, ongoing: true)
        delayTracker.simulateDelay(duration: 0.8, ongoing: true)

        // -- Assert --
        let innerHang = try XCTUnwrap(innerCallbacks.first)
        XCTAssertEqual(innerHang.state, .started)

        sut.removeObserver(token: outerToken)
        if let innerToken { sut.removeObserver(token: innerToken) }
    }

    func testHandler_whenCallingSelfRemove_shouldNotDeadlock() {
        // Proves handlers are invoked outside the observers lock.
        // A handler that removes itself would trap if called under the lock.

        // -- Arrange --
        let delayTracker = MockSentryRunLoopDelayTracker()
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker, options: SentryHangOptions(), dependencies: SentryDependencyContainer.sharedInstance())
        let callbacks = Invocations<SentryAppHang>()

        let keepAliveToken = sut.addObserver(threshold: 10.0) { _ in }

        var selfToken: SentryAppHangTrackerObserverToken!
        selfToken = sut.addObserver(threshold: 0.25) { [weak sut] hang in
            callbacks.record(hang)
            if hang.state == .started {
                sut?.removeObserver(token: selfToken)
            }
        }

        // -- Act --
        delayTracker.simulateDelay(duration: 0.5, ongoing: true)
        delayTracker.simulateDelay(duration: 0.8, ongoing: true)

        // -- Assert --
        XCTAssertEqual(callbacks.count, 1, "Self-removed observer must not receive further notifications")

        sut.removeObserver(token: keepAliveToken)
    }

    func testRemoveObserver_whenClosureDestroyed_shouldDestroyOutsideLock() {
        // Proves the removed ObserverEntry's closure is destroyed after the
        // lock is released. A sentinel object captured by the closure calls
        // back into the tracker from its deinit. If deinit ran while the lock
        // was held, os_unfair_lock would trap (non-reentrant).

        // -- Arrange --
        let delayTracker = MockSentryRunLoopDelayTracker()
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker, options: SentryHangOptions(), dependencies: SentryDependencyContainer.sharedInstance())
        let keepAliveToken = sut.addObserver(threshold: 10.0) { _ in }

        var deinitCalled = false

        var token: SentryAppHangTrackerObserverToken!
        autoreleasepool {
            let sentinel = DeinitSentinel(tracker: sut, onDeinit: { deinitCalled = true })
            token = sut.addObserver(threshold: 0.25) { [sentinel] _ in
                withExtendedLifetime(sentinel) {}
            }
        }

        // -- Act --
        sut.removeObserver(token: token)

        // -- Assert --
        XCTAssertTrue(deinitCalled, "Sentinel should have been deallocated synchronously when closure was destroyed")

        sut.removeObserver(token: keepAliveToken)
    }

    func testProcessDelay_whenConcurrentWithAddRemove_shouldNotCrash() {
        // Stress-tests the SUT's mutex: a background thread fires processDelay
        // (via the mock) while the test thread adds/removes observers concurrently.

        // -- Arrange --
        let delayTracker = MockSentryRunLoopDelayTracker()
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker, options: SentryHangOptions(), dependencies: SentryDependencyContainer.sharedInstance())
        let iterations = 1_000
        let backgroundDone = expectation(description: "Background delays finished")

        var tokens: [SentryAppHangTrackerObserverToken] = []
        for _ in 0..<5 {
            let token = sut.addObserver(threshold: 0.1) { _ in }
            tokens.append(token)
        }

        // -- Act --
        DispatchQueue.global().async {
            for i in 0..<iterations {
                delayTracker.simulateDelay(duration: Double(i) * 0.001 + 0.2, ongoing: i % 3 != 0)
            }
            backgroundDone.fulfill()
        }

        for token in tokens {
            sut.removeObserver(token: token)
        }
        for _ in 0..<iterations {
            let token = sut.addObserver(threshold: 0.1) { _ in }
            sut.removeObserver(token: token)
        }

        // -- Assert --
        wait(for: [backgroundDone], timeout: 10)
    }

    func testAddObserver_afterAllRemovedAndStopped_shouldStartFreshTracking() throws {
        // -- Arrange --
        let delayTracker = MockSentryRunLoopDelayTracker()
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker, options: SentryHangOptions(), dependencies: SentryDependencyContainer.sharedInstance())
        let firstCallbacks = Invocations<SentryAppHang>()
        let token1 = sut.addObserver(threshold: 0.25) { hang in
            firstCallbacks.record(hang)
        }

        delayTracker.simulateDelay(duration: 0.5, ongoing: true)
        sut.removeObserver(token: token1)

        // -- Act --
        let secondCallbacks = Invocations<SentryAppHang>()
        let token2 = sut.addObserver(threshold: 0.25) { hang in
            secondCallbacks.record(hang)
        }
        defer { sut.removeObserver(token: token2) }

        delayTracker.simulateDelay(duration: 0.5, ongoing: true)
        delayTracker.simulateDelay(duration: 0.8, ongoing: false)

        // -- Assert --
        XCTAssertEqual(secondCallbacks.count, 2)

        let started = try XCTUnwrap(secondCallbacks.get(0))
        XCTAssertEqual(started.state, .started)
        XCTAssertEqual(started.duration, 0.5)

        let ended = try XCTUnwrap(secondCallbacks.get(1))
        XCTAssertEqual(ended.state, .ended)
        XCTAssertEqual(ended.duration, 0.8)
    }
}

#if (os(iOS) || os(tvOS) || os(visionOS) || os(macOS)) && !SENTRY_NO_UI_FRAMEWORK
final class SentryHangTrackingV3IntegrationTests: XCTestCase {
    func testObserve_whenProfilingThresholdReached_shouldStartSamplingAtConfiguredInterval() throws {
        // -- Arrange --
        let options = Options()
        options.experimental.hangs.enableV3 = true
        options.experimental.hangs.profilingThreshold = .milliseconds(500)
        options.experimental.hangs.profilingSampleInterval = .milliseconds(125)
        let dependencies = try TrackerDependencies(options: options.experimental.hangs)
        let integration = try XCTUnwrap(SentryHangTrackingV3Integration(with: options, dependencies: dependencies))
        defer { integration.uninstall() }
        dependencies.notificationCenter.post(name: Application.didBecomeActiveNotification, object: nil)

        // -- Act and assert --
        dependencies.delayTracker.simulateDelay(duration: 0.25, ongoing: true)
        XCTAssertTrue(dependencies.profilerQueue.dispatchAfterWorkItemInvocations.isEmpty)
        dependencies.delayTracker.simulateDelay(duration: 0.5, ongoing: true)
        XCTAssertEqual(dependencies.profilerQueue.dispatchAfterWorkItemInvocations.first?.interval, 0.125)
    }

    func testTracking_whenDelayIsBelowExactReportingThreshold_shouldNotBecomeReportable() throws {
        // -- Arrange --
        let oldDebug = SentrySDKLog.isDebug
        let oldLevel = SentrySDKLog.diagnosticLevel
        let oldOutput = SentrySDKLog.getLogOutput()
        defer {
            SentrySDKLog._configure(oldDebug, diagnosticLevel: oldLevel)
            SentrySDKLog.setOutput(oldOutput)
        }
        let logOutput = TestLogOutput(logsToConsole: false, thread: Thread.current)
        SentrySDKLog.setLogOutput(logOutput)
        SentrySDKLog._configure(true, diagnosticLevel: .debug)
        let options = Options()
        options.experimental.hangs.enableV3 = true
        options.experimental.hangs.reportingThreshold = SentryDuration(secondsComponent: 1, attosecondsComponent: 1)
        let dependencies = try TrackerDependencies(options: options.experimental.hangs)
        let integration = try XCTUnwrap(SentryHangTrackingV3Integration(with: options, dependencies: dependencies))
        defer { integration.uninstall() }
        dependencies.notificationCenter.post(name: Application.didBecomeActiveNotification, object: nil)

        // -- Act --
        dependencies.delayTracker.simulateDelay(duration: 1, ongoing: true)
        dependencies.delayTracker.simulateDelay(duration: 1.0.nextUp, ongoing: true)

        // -- Assert --
        let updates = logOutput.loggedMessages.filter { $0.contains("V3 app hang ongoing:") }
        XCTAssertEqual(updates.map { $0.contains("reporting eligible: true") }, [false, true])
    }

    #if (os(iOS) || os(tvOS)) && !SENTRY_NO_UI_FRAMEWORK
    func testLifecycle_whenForegroundHangRecoversInBackground_shouldKeepForegroundSamples() throws {
        // -- Arrange --
        let options = Options()
        options.experimental.hangs.enableV3 = true
        options.experimental.hangs.reportingThreshold = .seconds(1)
        let dependencies = try TrackerDependencies(options: options.experimental.hangs)
        let integration = try XCTUnwrap(SentryHangTrackingV3Integration(with: options, dependencies: dependencies))
        defer { integration.uninstall() }
        let center = dependencies.notificationCenter
        let delayTracker = dependencies.delayTracker
        center.post(name: Application.didBecomeActiveNotification, object: nil)
        dependencies.clock.setSystemUptime(1.25)
        delayTracker.simulateDelay(duration: 1.25, ongoing: true)
        let foregroundSampleTimers = dependencies.profilerQueue.dispatchAfterWorkItemInvocations.count
        XCTAssertGreaterThan(foregroundSampleTimers, 0)

        // -- Act --
        center.post(name: Application.willResignActiveNotification, object: nil)
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        let store = try XCTUnwrap(dependencies.appHangStore)
        XCTAssertTrue(store.pendingReports().isEmpty, "Backgrounding alone is not recovery")
        dependencies.clock.setSystemUptime(9)
        delayTracker.simulateDelay(duration: 9, ongoing: true)
        dependencies.profilerQueue.invokeLastDispatchAfterWorkItem()
        XCTAssertEqual(dependencies.profilerQueue.dispatchAfterWorkItemInvocations.count, foregroundSampleTimers)
        dependencies.clock.setSystemUptime(10)
        delayTracker.simulateDelay(duration: 10, ongoing: false)

        // -- Assert --
        let reports = store.pendingReports()
        XCTAssertEqual(reports.count, 1)
        let report = try XCTUnwrap(reports.first)
        XCTAssertFalse(report.isFatal)
        XCTAssertEqual(report.episode.episode.duration, .seconds(1.25))
        let payload = try XCTUnwrap(store.readDiagnostic(for: report))
        XCTAssertEqual(payload.frames.map(\.instructionAddress), ["0x1000"])
        XCTAssertEqual(payload.nodes.map(\.sampleCount), [1])
    }
    #endif

    #if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
    func testLifecycle_whenForegroundHangRecoversInBackground_shouldKeepForegroundDuration() throws {
        // -- Arrange --
        let oldDebug = SentrySDKLog.isDebug
        let oldLevel = SentrySDKLog.diagnosticLevel
        let oldOutput = SentrySDKLog.getLogOutput()
        defer {
            SentrySDKLog._configure(oldDebug, diagnosticLevel: oldLevel)
            SentrySDKLog.setOutput(oldOutput)
        }
        let logOutput = TestLogOutput(logsToConsole: false, thread: Thread.current)
        SentrySDKLog.setLogOutput(logOutput)
        SentrySDKLog._configure(true, diagnosticLevel: .debug)
        let options = Options()
        options.experimental.hangs.enableV3 = true
        options.experimental.hangs.reportingThreshold = .seconds(1)
        let dependencies = try TrackerDependencies(options: options.experimental.hangs)
        let integration = try XCTUnwrap(SentryHangTrackingV3Integration(with: options, dependencies: dependencies))
        defer { integration.uninstall() }
        let center = dependencies.notificationCenter
        let delayTracker = dependencies.delayTracker
        center.post(name: Application.didBecomeActiveNotification, object: nil)
        delayTracker.simulateDelay(duration: 1.25, ongoing: true)

        // -- Act --
        center.post(name: Application.willResignActiveNotification, object: nil)
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        delayTracker.simulateDelay(duration: 9, ongoing: true)
        XCTAssertEqual(delayTracker.observerCount, 1)
        XCTAssertFalse(logOutput.loggedMessages.contains { $0.contains("V3 app hang recovered:") })
        delayTracker.simulateDelay(duration: 10, ongoing: false)

        // -- Assert --
        let updates = logOutput.loggedMessages.filter { $0.contains("V3 app hang ") && $0.contains("sampling eligible:") }
        let expectedOutcomes = ["ongoing", "paused", "backgrounded", "recovered"]
        XCTAssertEqual(updates.count, expectedOutcomes.count)
        for (update, outcome) in zip(updates, expectedOutcomes) {
            XCTAssertTrue(update.contains("V3 app hang \(outcome): 1.25s"), update)
        }
        XCTAssertEqual(delayTracker.observerCount, 0)
    }
    #endif

    func testLifecycle_whenAppReactivatesOrSDKRestarts_shouldObserveExactlyOnce() throws {
        // -- Arrange --
        let options = Options()
        options.experimental.hangs.enableV3 = true
        let dependencies = try TrackerDependencies(options: options.experimental.hangs)
        let integration = try XCTUnwrap(SentryHangTrackingV3Integration(with: options, dependencies: dependencies))
        let center = dependencies.notificationCenter
        XCTAssertEqual(dependencies.delayTracker.observerCount, 0)

        // -- Act and assert --
        center.post(name: Application.didBecomeActiveNotification, object: nil)
        center.post(name: Application.didBecomeActiveNotification, object: nil)
        XCTAssertEqual(dependencies.delayTracker.observerCount, 1)

        center.post(name: Application.willResignActiveNotification, object: nil)
        XCTAssertEqual(dependencies.delayTracker.observerCount, 0)
        center.post(name: Application.didBecomeActiveNotification, object: nil)
        XCTAssertEqual(dependencies.delayTracker.observerCount, 1)

        integration.uninstall()
        center.post(name: Application.didBecomeActiveNotification, object: nil)
        XCTAssertEqual(dependencies.delayTracker.observerCount, 0)

        let restarted = try XCTUnwrap(SentryHangTrackingV3Integration(with: options, dependencies: dependencies))
        defer { restarted.uninstall() }
        center.post(name: Application.didBecomeActiveNotification, object: nil)
        XCTAssertEqual(dependencies.delayTracker.observerCount, 1)
        center.post(name: Application.willTerminateNotification, object: nil)
        XCTAssertEqual(dependencies.delayTracker.observerCount, 0)
    }
}
#endif

private typealias TrackerTestProviders = SentryHangTrackingV3IntegrationDependencies
    & SentryAppHangTrackerDependencies
    & SentryAppStateManager.Dependencies

private final class TrackerDependencies: TrackerTestProviders {
    let delayTracker = MockSentryRunLoopDelayTracker()
    let notificationCenter = NotificationCenter()
    var notificationCenterWrapper: SentryNSNotificationCenterWrapper { notificationCenter }
    let dispatchQueueWrapper = SentryDispatchQueueWrapper()
    let extensionDetector = SentryExtensionDetector(infoPlistWrapper: SentryInfoPlistWrapper())
    let threadInspector: SentryThreadInspector
    let debugImageProvider = SentryDebugImageProvider()
    let clock = TestCurrentDateProvider()
    var dateProvider: SentryCurrentDateProvider { clock }
    let profilerQueue = TestSentryDispatchQueueWrapper()
    let episodeQueue = TestSentryDispatchQueueWrapper()
    let reportQueue = TestSentryDispatchQueueWrapper()
    var appHangStackSamplingQueue: SentryDispatchQueueWrapper { profilerQueue }
    var appHangEpisodeProcessingQueue: SentryDispatchQueueWrapper { episodeQueue }
    let fileManager: SentryFileManager?
    let appHangStore: SentryAppHangStore?
    let currentRun = SentryCurrentRun()
    let sysctlWrapper = SentrySysctl()
    let debuggerStatusProvider: SentryDebuggerStatusProvider = SentrySysctl()
    lazy var appStateManager = SentryAppStateManager(releaseName: nil, dependencies: self)
    private let options: SentryHangOptions
    lazy var appHangTracker: SentryAppHangTracker = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker, options: options, dependencies: self)

    init(options: SentryHangOptions = SentryHangOptions()) throws {
        self.options = options
        let config = Options()
        config.dsn = "https://test@example.invalid/1"
        config.cacheDirectoryPath = NSTemporaryDirectory().appending(UUID().uuidString)
        let files = try SentryFileManager(options: config, dateProvider: clock, dispatchQueueWrapper: TestSentryDispatchQueueWrapper())
        fileManager = files
        appHangStore = SentryAppHangStore(
            fileManager: files, runId: currentRun.id, crashReporterState: TestSentryCrashReporterState(), reportQueue: reportQueue,
            persistence: SentryDefaultAppHangEpisodePersistence(collections: SentryDefaultHangCollectionStore(fileManager: files))
        )
        let main = SentryThread(threadId: 0)
        main.isMain = true
        let frame = Frame()
        frame.instructionAddress = "0x1000"
        main.stacktrace = SentryStacktrace(frames: [frame], registers: [:])
        let inspector = TestThreadInspector(options: nil)
        inspector.allThreads = [main]
        threadInspector = inspector
    }

    deinit {
        episodeQueue.dispatchAsyncInvocations.removeAll()
        profilerQueue.dispatchAsyncInvocations.removeAll()
        reportQueue.dispatchAsyncInvocations.removeAll()
        fileManager?.deleteAllFolders()
    }

    func application() -> SentryApplication? { nil }
}

private class MockSentryRunLoopDelayTracker: SentryRunLoopDelayTracker {
    private let observers = SentryMutex<[SentryRunLoopDelayTrackerObserverToken: SentryRunLoopDelayTrackerHandler]>([:])
    var observerCount: Int { observers.withLock { $0.count } }

    func addObserver(handler: @escaping SentryRunLoopDelayTrackerHandler) -> SentryRunLoopDelayTrackerObserverToken {
        let token = SentryRunLoopDelayTrackerObserverToken()
        observers.withLock { $0[token] = handler }
        return token
    }

    func removeObserver(token: SentryRunLoopDelayTrackerObserverToken) {
        observers.withLock { _ = $0.removeValue(forKey: token) }
    }

    func snapshotHandlers() -> [SentryRunLoopDelayTrackerHandler] {
        observers.withLock { Array($0.values) }
    }

    func simulateDelay(duration: TimeInterval, ongoing: Bool, observedAt: Date = TestCurrentDateProvider.defaultStartingDate) {
        let delay = SentryRunLoopDelay(duration: duration, isOngoing: ongoing, observedAt: observedAt)
        for observer in snapshotHandlers() {
            observer(delay)
        }
    }
}

/// Sentinel whose deinit calls back into the tracker to acquire the observers lock.
/// If deinit runs while the lock is already held, os_unfair_lock traps (non-reentrant).
private class DeinitSentinel {
    private weak var tracker: SentryDefaultAppHangTracker?
    private let onDeinit: () -> Void

    init(tracker: SentryDefaultAppHangTracker, onDeinit: @escaping () -> Void) {
        self.tracker = tracker
        self.onDeinit = onDeinit
    }

    deinit {
        if let tracker {
            let token = tracker.addObserver(threshold: 99.0) { _ in }
            tracker.removeObserver(token: token)
        }
        onDeinit()
    }
}
