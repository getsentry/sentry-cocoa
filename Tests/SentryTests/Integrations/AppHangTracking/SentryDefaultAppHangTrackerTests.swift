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

    func testRemoveObserver_whenRemovingEpisodeObserver_shouldLogWhetherItInterruptedAnEpisode() {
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
        let delayTracker = MockSentryRunLoopDelayTracker()
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker)
        let eligible = sut.addObserver(profilingThreshold: .milliseconds(250), reportingThreshold: .seconds(1)) { _ in }
        let belowThreshold = sut.addObserver(profilingThreshold: .seconds(1), reportingThreshold: .seconds(2)) { _ in }
        delayTracker.simulateDelay(duration: 0.5, ongoing: true)

        // -- Act --
        sut.removeObserver(token: eligible)
        sut.removeObserver(token: belowThreshold)

        // -- Assert --
        let messages = logOutput.loggedMessages
        XCTAssertEqual(messages.filter { $0.contains("interrupted an ongoing 0.5s episode") }.count, 1)
        XCTAssertEqual(messages.filter { $0.contains("no eligible episode to interrupt") }.count, 1)
    }

    func testRemoveObserver_whenOngoingCallbackIsInFlight_shouldDeliverInterruptionLast() throws {
        // -- Arrange --
        let delayTracker = MockSentryRunLoopDelayTracker()
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker)
        let callbackStarted = expectation(description: "Ongoing callback started")
        let pollingFinished = expectation(description: "Polling callback returned")
        let resumeCallback = DispatchSemaphore(value: 0)
        let outcomes = Invocations<SentryAppHangEpisode.Outcome>()
        let token = sut.addObserver(profilingThreshold: .milliseconds(250), reportingThreshold: .seconds(1)) { episode in
            if episode.outcome == .ongoing {
                callbackStarted.fulfill()
                _ = resumeCallback.wait(timeout: .now() + 5)
            }
            outcomes.record(episode.outcome)
        }
        let handler = try XCTUnwrap(delayTracker.snapshotHandlers().first)
        DispatchQueue.global().async {
            handler(.init(duration: 1, isOngoing: true))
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
        let delayTracker = MockSentryRunLoopDelayTracker()
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker)
        let first = sut.addObserver(profilingThreshold: .milliseconds(250), reportingThreshold: .seconds(1)) { _ in }
        let oldHandler = try XCTUnwrap(delayTracker.snapshotHandlers().first)
        delayTracker.simulateDelay(duration: 0.5, ongoing: true)
        sut.removeObserver(token: first)
        let callbacks = Invocations<SentryAppHangEpisode>()
        let second = sut.addObserver(profilingThreshold: .milliseconds(250), reportingThreshold: .seconds(1)) { callbacks.record($0) }
        defer { sut.removeObserver(token: second) }

        // -- Act --
        oldHandler(.init(duration: 2, isOngoing: true))
        oldHandler(.init(duration: 3, isOngoing: false))
        delayTracker.simulateDelay(duration: 0.5, ongoing: true)
        delayTracker.simulateDelay(duration: 0.6, ongoing: false)

        // -- Assert --
        XCTAssertEqual(callbacks.invocations.map(\.duration), [.seconds(0.5), .seconds(0.6)])
        XCTAssertEqual(callbacks.invocations.map(\.outcome), [.ongoing, .recovered])
    }

    func testAddObserver_whenDelayCrossesBothThresholds_shouldNotifyOnlyOnTransitions() {
        // -- Arrange --
        let delayTracker = MockSentryRunLoopDelayTracker()
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker)
        let callbacks = Invocations<SentryAppHangEpisode>()
        let token = sut.addObserver(profilingThreshold: .milliseconds(250), reportingThreshold: .seconds(1)) { callbacks.record($0) }

        // -- Act --
        delayTracker.simulateDelay(duration: 0.2, ongoing: true)
        delayTracker.simulateDelay(duration: 0.25, ongoing: true)
        delayTracker.simulateDelay(duration: 0.5, ongoing: true)
        delayTracker.simulateDelay(duration: 1, ongoing: true)
        delayTracker.simulateDelay(duration: 1.1, ongoing: true)
        sut.removeObserver(token: token)
        delayTracker.simulateDelay(duration: 1.2, ongoing: false)

        // -- Assert --
        let episodes = callbacks.invocations
        XCTAssertEqual(episodes.map(\.duration), [.milliseconds(250), .seconds(1), .seconds(1.1)])
        XCTAssertEqual(episodes.map(\.outcome), [.ongoing, .ongoing, .interrupted])
        XCTAssertEqual(episodes.map(\.isSamplingEligible), [true, true, true])
        XCTAssertEqual(episodes.map(\.isReportingEligible), [false, true, true])
    }

    func testAddObserver_whenDelayExceedsThreshold_shouldNotifyObserver() throws {
        // -- Arrange --
        let delayTracker = MockSentryRunLoopDelayTracker()
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker)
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
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker)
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
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker)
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
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker)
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
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker)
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
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker)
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
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker)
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
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker)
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
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker)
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
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker)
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
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker)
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
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker)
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
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker)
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
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker)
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
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker)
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
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker)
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
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker)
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
        let sut = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker)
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

final class SentryAppHangObservationTests: XCTestCase {
    func testObserve_whenNoOngoingDelayWasObserved_shouldIgnoreRecovery() {
        // -- Arrange --
        var observation = SentryAppHangObservation(profilingThreshold: .milliseconds(250), reportingThreshold: .seconds(1))

        // -- Act --
        let recovered = observation.observe(.init(duration: 2, isOngoing: false))

        // -- Assert --
        XCTAssertNil(recovered)
    }

    func testObserve_whenProfilingThresholdReached_shouldNotMakeDelayReportable() throws {
        // -- Arrange --
        var observation = SentryAppHangObservation(profilingThreshold: .milliseconds(250), reportingThreshold: .seconds(1))

        // -- Act --
        let belowThreshold = observation.observe(.init(duration: 0.24, isOngoing: true))
        let sampling = try XCTUnwrap(observation.observe(.init(duration: 0.25, isOngoing: true)))
        let recovered = try XCTUnwrap(observation.observe(.init(duration: 0.9, isOngoing: false)))

        // -- Assert --
        XCTAssertNil(belowThreshold)
        XCTAssertTrue(sampling.isSamplingEligible)
        XCTAssertFalse(sampling.isReportingEligible)
        XCTAssertEqual(sampling.outcome, .ongoing)
        XCTAssertEqual(recovered.outcome, .recovered)
        XCTAssertFalse(recovered.isReportingEligible)
    }

    func testObserve_whenReportingThresholdReached_shouldUpdateEligibilityAndTrackRecovery() throws {
        // -- Arrange --
        var observation = SentryAppHangObservation(profilingThreshold: .milliseconds(250), reportingThreshold: .seconds(1))
        _ = observation.observe(.init(duration: 0.25, isOngoing: true))

        // -- Act --
        let reportable = try XCTUnwrap(observation.observe(.init(duration: 1, isOngoing: true)))
        let steady = observation.observe(.init(duration: 1.1, isOngoing: true))
        let recovered = try XCTUnwrap(observation.observe(.init(duration: 1.2, isOngoing: false)))

        // -- Assert --
        XCTAssertTrue(reportable.isSamplingEligible)
        XCTAssertTrue(reportable.isReportingEligible)
        XCTAssertEqual(reportable.outcome, .ongoing)
        XCTAssertNil(steady)
        XCTAssertEqual(recovered.outcome, .recovered)
        XCTAssertEqual(recovered.duration, .seconds(1.2))
        XCTAssertTrue(recovered.isReportingEligible)
        XCTAssertNil(observation.interrupt())
    }

    func testObserve_whenReportingThresholdWasReached_shouldKeepRecoveryReportable() throws {
        // -- Arrange --
        var observation = SentryAppHangObservation(profilingThreshold: .milliseconds(250), reportingThreshold: .seconds(1))
        let reportable = try XCTUnwrap(observation.observe(.init(duration: 1, isOngoing: true)))
        XCTAssertTrue(reportable.isReportingEligible)

        // -- Act --
        let recovered = try XCTUnwrap(observation.observe(.init(duration: 1.0.nextDown, isOngoing: false)))

        // -- Assert --
        XCTAssertEqual(recovered.outcome, .recovered)
        XCTAssertTrue(recovered.isReportingEligible)
    }

    func testObserve_whenRecoveryReachesReportingThreshold_shouldNotStartSamplingRetroactively() throws {
        // -- Arrange --
        var observation = SentryAppHangObservation(profilingThreshold: .seconds(1), reportingThreshold: .milliseconds(250))
        _ = observation.observe(.init(duration: 0.2, isOngoing: true))

        // -- Act --
        let recovered = try XCTUnwrap(observation.observe(.init(duration: 0.25, isOngoing: false)))

        // -- Assert --
        XCTAssertTrue(recovered.isReportingEligible)
        XCTAssertFalse(recovered.isSamplingEligible)
        XCTAssertEqual(recovered.outcome, .recovered)
    }

    func testPause_whenReportableDelayBackgrounds_shouldRetainOnlyForegroundDurationUntilRecovery() throws {
        // -- Arrange --
        var observation = SentryAppHangObservation(profilingThreshold: .milliseconds(250), reportingThreshold: .seconds(1))
        let ongoing = try XCTUnwrap(observation.observe(.init(duration: 1.25, isOngoing: true)))

        // -- Act --
        let deactivation = observation.pause(backgrounded: false)
        let background = observation.pause(backgrounded: true)
        let suspended = observation.observe(.init(duration: 9, isOngoing: true))
        let recovery = observation.observe(.init(duration: 10, isOngoing: false))

        // -- Assert --
        XCTAssertTrue(deactivation.retained)
        XCTAssertEqual(deactivation.update?.outcome, .paused)
        XCTAssertTrue(background.retained)
        XCTAssertEqual(background.update?.outcome, .backgrounded)
        XCTAssertNil(suspended)
        XCTAssertEqual(recovery?.id, ongoing.id)
        XCTAssertEqual(recovery?.outcome, .recovered)
        XCTAssertEqual(recovery?.duration, .seconds(1.25))
    }

    func testInterrupt_whenDelayOngoing_shouldRetainLastActiveDurationWithoutInferringRecovery() throws {
        // -- Arrange --
        var observation = SentryAppHangObservation(profilingThreshold: .milliseconds(250), reportingThreshold: .seconds(1))
        _ = observation.observe(.init(duration: 1.1, isOngoing: true))
        _ = observation.observe(.init(duration: 1.2, isOngoing: true))

        // -- Act --
        let interrupted = try XCTUnwrap(observation.interrupt())
        let staleRecovery = observation.observe(.init(duration: 30, isOngoing: false))

        // -- Assert --
        XCTAssertEqual(interrupted.outcome, .interrupted)
        XCTAssertEqual(interrupted.duration, .seconds(1.2))
        XCTAssertTrue(interrupted.isReportingEligible)
        XCTAssertNil(staleRecovery)
        XCTAssertNil(observation.interrupt())
    }
}

#if (os(iOS) || os(tvOS) || os(visionOS) || os(macOS)) && !SENTRY_NO_UI_FRAMEWORK
final class SentryHangTrackingV3IntegrationTests: XCTestCase {
    private struct Dependencies: SentryHangTrackingV3IntegrationDependencies, SentryAppHangProfilerDependencies, DebuggerStatusProviderProvider, FileManagerProvider, SysctlProvider, CurrentRunProvider {
        let delayTracker = MockSentryRunLoopDelayTracker()
        let appHangTracker: SentryAppHangTracker
        let notificationCenter = NotificationCenter()
        var notificationCenterWrapper: SentryNSNotificationCenterWrapper { notificationCenter }
        let dispatchQueueWrapper = SentryDispatchQueueWrapper()
        let extensionDetector = SentryExtensionDetector(infoPlistWrapper: SentryInfoPlistWrapper())
        private let inspector = TestThreadInspector(options: nil)
        var threadInspector: SentryThreadInspector { inspector }
        let debugImageProvider = SentryDebugImageProvider()
        let clock = TestCurrentDateProvider()
        var dateProvider: SentryCurrentDateProvider { clock }
        let profilerQueue = TestSentryDispatchQueueWrapper()
        let recovered = Invocations<(episode: SentryAppHangEpisode, diagnostic: SentryAppHangProfiler.Diagnostic)>()
        let fileManager: SentryFileManager? = nil
        let currentRun = SentryCurrentRun()
        let sysctlWrapper = SentrySysctl()
        let debuggerStatusProvider: SentryDebuggerStatusProvider = SentrySysctl()
        var appStateManager: SentryAppStateManager { SentryAppStateManager(releaseName: nil, dependencies: self) }

        init() {
            appHangTracker = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker)
            let main = SentryThread(threadId: 0)
            main.isMain = true
            let frame = Frame()
            frame.instructionAddress = "0x1000"
            main.stacktrace = SentryStacktrace(frames: [frame], registers: [:])
            inspector.allThreads = [main]
        }

        func application() -> SentryApplication? { nil }

        func capturePendingAppHangs() { }

        func getAppHangProfiler(interval: TimeInterval, maxDuration: TimeInterval, onFinished: @escaping SentryAppHangProfiler.Completion) -> SentryAppHangProfiler {
            SentryAppHangProfiler(interval: interval, maxDuration: maxDuration, dependencies: self, queue: profilerQueue) { [recovered] episode, diagnostic in
                if episode.outcome == .recovered { recovered.record((episode, diagnostic)) }
                onFinished(episode, diagnostic)
            }
        }
    }

    func testObserve_whenProfilingThresholdReached_shouldStartSamplingAtConfiguredInterval() throws {
        // -- Arrange --
        let dependencies = Dependencies()
        let options = Options()
        options.experimental.hangs.enableV3 = true
        options.experimental.hangs.profilingThreshold = .milliseconds(500)
        options.experimental.hangs.profilingSampleInterval = .milliseconds(125)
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
        let dependencies = Dependencies()
        let options = Options()
        options.experimental.hangs.enableV3 = true
        options.experimental.hangs.reportingThreshold = SentryDuration(secondsComponent: 1, attosecondsComponent: 1)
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
        let dependencies = Dependencies()
        let options = Options()
        options.experimental.hangs.enableV3 = true
        options.experimental.hangs.reportingThreshold = .seconds(1)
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
        XCTAssertTrue(dependencies.recovered.isEmpty, "Backgrounding alone is not recovery")
        dependencies.clock.setSystemUptime(9)
        delayTracker.simulateDelay(duration: 9, ongoing: true)
        dependencies.profilerQueue.invokeLastDispatchAfterWorkItem()
        XCTAssertEqual(dependencies.profilerQueue.dispatchAfterWorkItemInvocations.count, foregroundSampleTimers)
        dependencies.clock.setSystemUptime(10)
        delayTracker.simulateDelay(duration: 10, ongoing: false)

        // -- Assert --
        let result = try XCTUnwrap(dependencies.recovered.first, "Expected recovery after backgrounding")
        XCTAssertEqual(dependencies.recovered.count, 1)
        XCTAssertEqual(result.episode.duration, .seconds(1.25))
        let payload = try result.diagnostic.get()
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
        let dependencies = Dependencies()
        let options = Options()
        options.experimental.hangs.enableV3 = true
        options.experimental.hangs.reportingThreshold = .seconds(1)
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
        let dependencies = Dependencies()
        let options = Options()
        options.experimental.hangs.enableV3 = true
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

    func simulateDelay(duration: TimeInterval, ongoing: Bool) {
        for observer in snapshotHandlers() {
            observer(.init(duration: duration, isOngoing: ongoing))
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
