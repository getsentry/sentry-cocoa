@_spi(Private) import SentryTestUtils
@_spi(Private) @testable import Sentry
import _SentryPrivate
import Foundation
import XCTest

#if os(iOS) || os(tvOS) || os(visionOS)
class SentryTimeToDisplayTrackerTest: XCTestCase {

    private class Fixture {
        let dateProvider = TestCurrentDateProvider()
        let dispatchQueue = TestSentryDispatchQueueWrapper()
        let displayLinkWrapper = TestDisplayLinkWrapper()
        let framesTracker: SentryFramesTracker

        init() throws {
            framesTracker = SentryFramesTracker(
                displayLinkWrapper: displayLinkWrapper,
                dateProvider: dateProvider,
                dispatchQueueWrapper: dispatchQueue,
                notificationCenter: TestNSNotificationCenterWrapper(),
                delayedFramesTracker: TestDelayedWrapper(keepDelayedFramesDuration: 0, dateProvider: dateProvider)
            )
            SentryDependencyContainer.sharedInstance().framesTracker = framesTracker
            framesTracker.start()

            SentryDependencyContainer.sharedInstance().dateProvider = dateProvider
            SentryDependencyContainer.sharedInstance().dispatchQueueWrapper = dispatchQueue
        }

        func getSut(name: String, waitForFullDisplay: Bool) -> SentryTimeToDisplayTracker {
            return SentryTimeToDisplayTracker(name: name, waitForFullDisplay: waitForFullDisplay, dispatchQueueWrapper: dispatchQueue)
        }
        
        func getTracer() throws -> SentryTracer {
            let options = Options()
            options.dsn = TestConstants.dsnForTestCase(type: SentryTimeToDisplayTrackerTest.self)

            let fileManager = try TestFileManager(
                options: options,
                dateProvider: dateProvider,
                dispatchQueueWrapper: dispatchQueue
            )

            let hub = TestHub(client: SentryClientInternal(options: options, fileManager: fileManager), andScope: nil)
            return SentryTracer(transactionContext: TransactionContext(operation: "ui.load"), hub: hub, configuration: SentryTracerConfiguration(block: {
                $0.waitForChildren = true
            }))
        }
    }

    private var fixture: Fixture!

    override func setUpWithError() throws {
        try super.setUpWithError()
        // Ensure app start measurement is cleared before each test to avoid interference
        // from previous tests that might have set it
        SentrySDKInternal.setAppStartMeasurement(nil)
        fixture = try Fixture()
    }

    override func tearDown() {
        super.tearDown()
        // swiftlint:disable:next avoid_clear_test_state - just disabled to allow adding the SwiftLint rule. Please double check if you can remove this when touching this.
        clearTestState()
    }
    
    /// This can happen when a UIViewController is presented when the app is in the background.
    func testNoSpansCreated_WhenFramesTrackerNotRunning() throws {
        fixture.framesTracker.stop()
        
        let sut = fixture.getSut(name: "UIViewController", waitForFullDisplay: false)
        
        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 7))
        let tracer = try fixture.getTracer()
        
        XCTAssertFalse(sut.start(for: tracer))
        
        sut.reportInitialDisplay()
        sut.reportFullyDisplayed()
        
        fixture.framesTracker.start()
        XCTAssertEqual(tracer.children.count, 0)
    }

    func testReportInitialDisplay_notWaitingForFullDisplay() throws {
        let sut = fixture.getSut(name: "UIViewController", waitForFullDisplay: false)

        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 7))
        let tracer = try fixture.getTracer()

        XCTAssertTrue(sut.start(for: tracer))
        XCTAssertEqual(tracer.children.count, 1)
        XCTAssertEqual(self.fixture.framesTracker.listenersCount, 1)

        let ttidSpan = try XCTUnwrap(tracer.children.first, "Expected a TTID span")
        XCTAssertEqual(ttidSpan.startTimestamp, fixture.dateProvider.date())

        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 9))
        sut.reportInitialDisplay()
        XCTAssertNil(ttidSpan.timestamp)
        XCTAssertFalse(ttidSpan.isFinished)
        
        fixture.displayLinkWrapper.normalFrame()
        tracer.finish()

        XCTAssertEqual(ttidSpan.timestamp, fixture.dateProvider.date())
        XCTAssertEqual(ttidSpan.isFinished, true)
        XCTAssertEqual(ttidSpan.spanDescription, "UIViewController initial display")
        XCTAssertEqual(ttidSpan.operation, SentrySpanOperationUiLoadInitialDisplay)
        XCTAssertEqual(ttidSpan.origin, SentryTraceOriginAutoUITimeToDisplay)

        assertMeasurement(tracer: tracer, name: "time_to_initial_display", duration: 2_000)

        XCTAssertEqual(self.fixture.framesTracker.listenersCount, 0)
    }

    func testReportInitialDisplay_waitForFullDisplay() throws {
        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 7))

        let sut = fixture.getSut(name: "UIViewController", waitForFullDisplay: true)
        let tracer = try fixture.getTracer()

        sut.start(for: tracer)
        XCTAssertEqual(tracer.children.count, 2)

        let ttidSpan = sut.initialDisplaySpan
        XCTAssertEqual(ttidSpan?.startTimestamp, fixture.dateProvider.date())

        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 9))
        sut.reportInitialDisplay()
        fixture.displayLinkWrapper.normalFrame()

        XCTAssertEqual(ttidSpan?.isFinished, true)
        XCTAssertEqual(ttidSpan?.timestamp, Date(timeIntervalSince1970: 9))
        XCTAssertNil(tracer.measurements["time_to_initial_display"])

        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 11))
        sut.reportFullyDisplayed()
        
        // TTFD not reported yet cause we wait for the next frame
        XCTAssertEqual(sut.fullDisplaySpan?.startTimestamp, ttidSpan?.startTimestamp)
        XCTAssertNil(sut.fullDisplaySpan?.timestamp)
        XCTAssertNil(tracer.measurements["time_to_full_display"])
        
        XCTAssertEqual(self.fixture.framesTracker.listenersCount, 1)
    }

    func testReportFullDisplay_notWaitingForFullDisplay() throws {
        let sut = fixture.getSut(name: "UIViewController", waitForFullDisplay: false)
        let tracer = try fixture.getTracer()

        sut.start(for: tracer)

        sut.reportInitialDisplay()
        fixture.displayLinkWrapper.normalFrame()

        sut.reportFullyDisplayed()

        XCTAssertNil(sut.fullDisplaySpan)
        XCTAssertEqual(tracer.children.count, 1)
        XCTAssertNil(tracer.measurements["time_to_full_display"])
        
        XCTAssertEqual(self.fixture.framesTracker.listenersCount, 0)
    }
    
    func testReportFullDisplay_waitingForFullDisplay() throws {
        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 9))

        let sut = fixture.getSut(name: "UIViewController", waitForFullDisplay: true)
        let tracer = try fixture.getTracer()

        sut.start(for: tracer)

        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 10))
        sut.reportInitialDisplay()
        fixture.displayLinkWrapper.normalFrame()

        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 11))
        sut.reportFullyDisplayed()

        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 12))
        fixture.displayLinkWrapper.normalFrame()
        
        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 13))
        tracer.finish()

        XCTAssertNotNil(sut.fullDisplaySpan)
        XCTAssertEqual(sut.fullDisplaySpan?.startTimestamp, Date(timeIntervalSince1970: 9))
        XCTAssertEqual(sut.fullDisplaySpan?.timestamp, Date(timeIntervalSince1970: 12))
        XCTAssertEqual(sut.fullDisplaySpan?.status, .ok)

        XCTAssertEqual(sut.fullDisplaySpan?.spanDescription, "UIViewController full display")
        XCTAssertEqual(sut.fullDisplaySpan?.operation, SentrySpanOperationUiLoadFullDisplay)
        XCTAssertEqual(sut.fullDisplaySpan?.origin, SentryTraceOriginManualUITimeToDisplay)
        
        assertMeasurement(tracer: tracer, name: "time_to_full_display", duration: 3_000)
        
        XCTAssertEqual(self.fixture.framesTracker.listenersCount, 0)
    }
    
    func testWaitingForFullDisplay_ReportFullDisplayBeforeInitialDisplay() throws {
        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 9))
        let sut = fixture.getSut(name: "UIViewController", waitForFullDisplay: true)

        let tracer = try fixture.getTracer()
        sut.start(for: tracer)

        fixture.displayLinkWrapper.normalFrame()

        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 11))
        sut.reportFullyDisplayed()
        
        fixture.displayLinkWrapper.normalFrame()

        XCTAssertFalse(try XCTUnwrap(sut.fullDisplaySpan?.isFinished))
        XCTAssertFalse(try XCTUnwrap(sut.initialDisplaySpan?.isFinished))
        
        sut.reportInitialDisplay()
        
        XCTAssertFalse(try XCTUnwrap(sut.fullDisplaySpan?.isFinished))
        XCTAssertFalse(try XCTUnwrap(sut.initialDisplaySpan?.isFinished))
        
        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 12))
        fixture.displayLinkWrapper.normalFrame()
        tracer.finish()
        
        let initialDisplaySpan = try XCTUnwrap(sut.initialDisplaySpan)
        let fullDisplaySpan = try XCTUnwrap(sut.fullDisplaySpan)
        XCTAssertTrue(initialDisplaySpan.isFinished)
        XCTAssertEqual(initialDisplaySpan.timestamp, Date(timeIntervalSince1970: 12))
        XCTAssertEqual(initialDisplaySpan.status, .ok)
        assertMeasurement(tracer: tracer, name: "time_to_initial_display", duration: 3_000)
        
        XCTAssertTrue(fullDisplaySpan.isFinished)
        XCTAssertEqual(fullDisplaySpan.timestamp, Date(timeIntervalSince1970: 12))
        XCTAssertEqual(fullDisplaySpan.status, .ok)
        assertMeasurement(tracer: tracer, name: "time_to_full_display", duration: 3_000)
        
        XCTAssertEqual(self.fixture.framesTracker.listenersCount, 0)
    }
    
    func testTracerFinishesBeforeReportInitialDisplay_FinishesInitialDisplaySpan() throws {
        let sut = fixture.getSut(name: "UIViewController", waitForFullDisplay: false)

        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 7))
        let tracer = try fixture.getTracer()

        sut.start(for: tracer)
        XCTAssertEqual(tracer.children.count, 1)
        XCTAssertEqual(self.fixture.framesTracker.listenersCount, 1)

        let ttidSpan = try XCTUnwrap(tracer.children.first, "Expected a TTID span")
        XCTAssertEqual(ttidSpan.startTimestamp, fixture.dateProvider.date())

        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 9))
        
        tracer.finish()

        XCTAssertEqual(ttidSpan.timestamp, fixture.dateProvider.date())
        XCTAssertEqual(ttidSpan.isFinished, true)
        XCTAssertEqual(ttidSpan.spanDescription, "UIViewController initial display")
        XCTAssertEqual(ttidSpan.status, .ok)

        assertMeasurement(tracer: tracer, name: "time_to_initial_display", duration: 2_000)

        XCTAssertEqual(self.fixture.framesTracker.listenersCount, 0)
    }

    func testCheckInitialTime() throws {
        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 9))
        fixture.dateProvider.driftTimeForEveryRead = true

        let sut = fixture.getSut(name: "UIViewController", waitForFullDisplay: true)
        let tracer = try fixture.getTracer()

        sut.start(for: tracer)

        XCTAssertNotNil(sut.fullDisplaySpan)
        XCTAssertEqual(sut.fullDisplaySpan?.startTimestamp, tracer.startTimestamp)
        XCTAssertEqual(sut.initialDisplaySpan?.startTimestamp, tracer.startTimestamp)
    }
    
    func testReportFullyDisplayed_AfterTracerTimesOut() throws {
        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 9))

        let tracer = try fixture.getTracer()
        
        let sut = fixture.getSut(name: "UIViewController", waitForFullDisplay: true)

        sut.start(for: tracer)

        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 10))
        sut.reportInitialDisplay()
        fixture.displayLinkWrapper.normalFrame()

        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 11))

        // Deadline timeout for tracer times out
        fixture.dispatchQueue.invokeLastDispatchAfter()

        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 12))
        sut.reportFullyDisplayed()
        
        let ttidSpan = sut.initialDisplaySpan
        XCTAssertEqual(ttidSpan?.startTimestamp, Date(timeIntervalSince1970: 9))
        XCTAssertEqual(ttidSpan?.timestamp, Date(timeIntervalSince1970: 10))
        XCTAssertEqual(ttidSpan?.status, .ok)
        assertMeasurement(tracer: tracer, name: "time_to_initial_display", duration: 1_000)
        
        let ttfdSpan = sut.fullDisplaySpan
        XCTAssertEqual(ttfdSpan?.startTimestamp, ttidSpan?.startTimestamp)
        XCTAssertEqual(ttfdSpan?.timestamp, ttidSpan?.timestamp)
        XCTAssertEqual(ttfdSpan?.status, .deadlineExceeded)
        XCTAssertEqual(ttfdSpan?.spanDescription, "UIViewController full display - Deadline Exceeded")
        XCTAssertEqual(ttfdSpan?.operation, SentrySpanOperationUiLoadFullDisplay)
        XCTAssertEqual(ttfdSpan?.origin, SentryTraceOriginManualUITimeToDisplay)
        
        assertMeasurement(tracer: tracer, name: "time_to_full_display", duration: 1_000)
    }
    
    func testReportFullyDisplayed_GetsDispatchedOnMainQueue() {
        let dispatchQueueWrapper = TestSentryDispatchQueueWrapper()
        
        let sut = SentryTimeToDisplayTracker(name: "UIViewController", waitForFullDisplay: true, dispatchQueueWrapper: dispatchQueueWrapper)
        
        let invocationsBefore = dispatchQueueWrapper.blockOnMainInvocations.count
        sut.reportFullyDisplayed()
        
        let expectedInvocations = invocationsBefore + 1
        XCTAssertEqual(dispatchQueueWrapper.blockOnMainInvocations.count, expectedInvocations, "reportFullyDisplayed should be dispatched on the main queue. ")
    }
    
    func testNotWaitingForFullyDisplayed_AfterTracerTimesOut() throws {
        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 9))

        let tracer = try fixture.getTracer()
        
        let sut = fixture.getSut(name: "UIViewController", waitForFullDisplay: false)

        sut.start(for: tracer)

        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 10))
        sut.reportInitialDisplay()
        fixture.displayLinkWrapper.normalFrame()

        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 11))

        // Deadline timeout for tracer times out
        fixture.dispatchQueue.invokeLastDispatchAfter()

        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 12))
        sut.reportFullyDisplayed()
        
        assertMeasurement(tracer: tracer, name: "time_to_initial_display", duration: 1_000)
        let ttidSpan = sut.initialDisplaySpan
        XCTAssertEqual(ttidSpan?.startTimestamp, Date(timeIntervalSince1970: 9))
        XCTAssertEqual(ttidSpan?.timestamp, Date(timeIntervalSince1970: 10))
        XCTAssertEqual(ttidSpan?.status, .ok)
        
        XCTAssertNil(sut.fullDisplaySpan)
        XCTAssertNil(tracer.measurements["time_to_full_display"])
    }
    
    func testTracerWithAppStartData_notWaitingForFullDisplay() throws {
        let appStartMeasurement = TestData.getAppStartMeasurement(type: .cold, appStartTimestamp: Date(timeIntervalSince1970: 6), runtimeInitSystemTimestamp: 6_000_000_000)
        SentrySDKInternal.setAppStartMeasurement(appStartMeasurement)
        
        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 7))

        let sut = fixture.getSut(name: "UIViewController", waitForFullDisplay: false)
        let tracer = try fixture.getTracer()

        sut.start(for: tracer)

        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 8))
        sut.reportInitialDisplay()
        fixture.displayLinkWrapper.normalFrame()
        
        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 9))
        sut.reportFullyDisplayed()
        fixture.displayLinkWrapper.normalFrame()
        
        tracer.finish()
        
        let ttidSpan = sut.initialDisplaySpan
        XCTAssertEqual(ttidSpan?.isFinished, true)
        XCTAssertEqual(ttidSpan?.startTimestamp, tracer.startTimestamp)
        XCTAssertEqual(ttidSpan?.timestamp, Date(timeIntervalSince1970: 8))
        assertMeasurement(tracer: tracer, name: "time_to_initial_display", duration: 2_000)

        XCTAssertNil(sut.fullDisplaySpan)
        XCTAssertNil(tracer.measurements["time_to_full_display"])
        
        XCTAssertEqual(self.fixture.framesTracker.listenersCount, 0)
    }
    
    func testTracerWithAppStartData_waitingForFullDisplay() throws {
        let appStartMeasurement = TestData.getAppStartMeasurement(type: .cold, appStartTimestamp: Date(timeIntervalSince1970: 6), runtimeInitSystemTimestamp: 6_000_000_000)
        SentrySDKInternal.setAppStartMeasurement(appStartMeasurement)
        
        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 7))

        let sut = fixture.getSut(name: "UIViewController", waitForFullDisplay: true)
        let tracer = try fixture.getTracer()

        sut.start(for: tracer)

        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 8))
        sut.reportInitialDisplay()
        fixture.displayLinkWrapper.normalFrame()
        
        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 9))
        sut.reportFullyDisplayed()
        fixture.displayLinkWrapper.normalFrame()
        
        tracer.finish()
        
        let ttidSpan = sut.initialDisplaySpan

        XCTAssertEqual(ttidSpan?.isFinished, true)
        XCTAssertEqual(ttidSpan?.startTimestamp, tracer.startTimestamp)
        XCTAssertEqual(ttidSpan?.timestamp, Date(timeIntervalSince1970: 8))
        assertMeasurement(tracer: tracer, name: "time_to_initial_display", duration: 2_000)

        XCTAssertEqual(sut.fullDisplaySpan?.startTimestamp, ttidSpan?.startTimestamp)
        XCTAssertEqual(sut.fullDisplaySpan?.timestamp, Date(timeIntervalSince1970: 9))
        assertMeasurement(tracer: tracer, name: "time_to_full_display", duration: 3_000)
        
        XCTAssertEqual(self.fixture.framesTracker.listenersCount, 0)
    }
    
    func testFinish_WithoutCallingReportFullyDisplayed() throws {
        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 9))

        let sut = fixture.getSut(name: "UIViewController", waitForFullDisplay: true)
        let tracer = try fixture.getTracer()

        sut.start(for: tracer)

        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 10))
        sut.reportInitialDisplay()
        fixture.displayLinkWrapper.normalFrame()

        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 11))
        sut.finishSpansIfNotFinished()

        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 12))
        fixture.displayLinkWrapper.normalFrame()
        
        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 13))
        tracer.finish()

        XCTAssertNotNil(sut.fullDisplaySpan)
        XCTAssertEqual(sut.fullDisplaySpan?.startTimestamp, Date(timeIntervalSince1970: 9))
        XCTAssertEqual(sut.fullDisplaySpan?.timestamp, Date(timeIntervalSince1970: 10))
        XCTAssertEqual(sut.fullDisplaySpan?.status, .deadlineExceeded)

        XCTAssertEqual(sut.fullDisplaySpan?.spanDescription, "UIViewController full display - Deadline Exceeded")
        XCTAssertEqual(sut.fullDisplaySpan?.operation, SentrySpanOperationUiLoadFullDisplay)
        XCTAssertEqual(sut.fullDisplaySpan?.origin, SentryTraceOriginManualUITimeToDisplay)
        
        assertMeasurement(tracer: tracer, name: "time_to_full_display", duration: 1_000)
        
        XCTAssertEqual(self.fixture.framesTracker.listenersCount, 0)
    }
    
    func testFinish_WithoutTTID() throws {
        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 9))

        let sut = fixture.getSut(name: "UIViewController", waitForFullDisplay: true)
        let tracer = try fixture.getTracer()

        sut.start(for: tracer)
        
        tracer.finish()

        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 10))

        sut.finishSpansIfNotFinished()

        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 11))
        
        let ttidSpan = try XCTUnwrap(sut.initialDisplaySpan)

        XCTAssertEqual(ttidSpan.isFinished, true)
        XCTAssertEqual(ttidSpan.startTimestamp, tracer.startTimestamp)
        XCTAssertEqual(ttidSpan.timestamp, Date(timeIntervalSince1970: 10))
        assertMeasurement(tracer: tracer, name: "time_to_initial_display", duration: 1_000)

        let fullDisplaySpan = try XCTUnwrap(sut.fullDisplaySpan)
        XCTAssertEqual(fullDisplaySpan.startTimestamp, tracer.startTimestamp)
        XCTAssertEqual(fullDisplaySpan.timestamp, ttidSpan.timestamp)
        XCTAssertEqual(fullDisplaySpan.status, .deadlineExceeded)

        XCTAssertEqual(fullDisplaySpan.spanDescription, "UIViewController full display - Deadline Exceeded")
        XCTAssertEqual(fullDisplaySpan.operation, SentrySpanOperationUiLoadFullDisplay)
        XCTAssertEqual(fullDisplaySpan.origin, SentryTraceOriginManualUITimeToDisplay)
        assertMeasurement(tracer: tracer, name: "time_to_full_display", duration: 1_000)
        
        XCTAssertEqual(self.fixture.framesTracker.listenersCount, 0)
    }
    
    func testFinishSpansIfNotFinished_FullyDisplayedRecorded_ButNoNewFrame() throws {
        // Arrange
        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 9))

        let tracer = try fixture.getTracer()
        
        let sut = fixture.getSut(name: "UIViewController", waitForFullDisplay: true)

        sut.start(for: tracer)

        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 10))
        sut.reportInitialDisplay()
        fixture.displayLinkWrapper.normalFrame()

        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 11))
        sut.reportFullyDisplayed()
        
        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 12))
        
        // Act
        sut.finishSpansIfNotFinished()
        
        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 13))
        tracer.finish()
        
        // Assert
        let ttidSpan = try XCTUnwrap(sut.initialDisplaySpan)
        XCTAssertEqual(ttidSpan.startTimestamp, Date(timeIntervalSince1970: 9))
        XCTAssertEqual(ttidSpan.timestamp, Date(timeIntervalSince1970: 10))
        XCTAssertEqual(ttidSpan.status, .ok)
        assertMeasurement(tracer: tracer, name: "time_to_initial_display", duration: 1_000)
        
        let ttfdSpan = try XCTUnwrap(sut.fullDisplaySpan)
        XCTAssertEqual(ttfdSpan.startTimestamp, ttidSpan.startTimestamp)
        XCTAssertEqual(ttfdSpan.timestamp, Date(timeIntervalSince1970: 12))
        XCTAssertEqual(ttfdSpan.status, .ok)
        XCTAssertEqual(ttfdSpan.spanDescription, "UIViewController full display")
        XCTAssertEqual(ttfdSpan.operation, SentrySpanOperationUiLoadFullDisplay)
        XCTAssertEqual(ttfdSpan.origin, SentryTraceOriginManualUITimeToDisplay)
        
        assertMeasurement(tracer: tracer, name: "time_to_full_display", duration: 3_000)
    }
    
    func testFinishSpansIfNotFinished_FullyDisplayedRecorded_RemovesListener() throws {
        // Arrange
        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 9))

        let tracer = try fixture.getTracer()
        
        let sut = fixture.getSut(name: "UIViewController", waitForFullDisplay: true)

        sut.start(for: tracer)

        sut.reportFullyDisplayed()
        
        // Act
        sut.finishSpansIfNotFinished()

        // Assert
        XCTAssertEqual(self.fixture.framesTracker.listenersCount, 0, "Frames tracker listener should be removed")
    }
    
    func testFinishSpansIfNotFinished_RemovesFramesTrackerListener() throws {
        // Arrange
        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 9))
        let tracer = try fixture.getTracer()
        let sut = fixture.getSut(name: "UIViewController", waitForFullDisplay: true)
        sut.start(for: tracer)

        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 10))
        sut.reportInitialDisplay()
        fixture.displayLinkWrapper.normalFrame()
        
        // Act
        sut.finishSpansIfNotFinished()
        
        // Assert
        XCTAssertEqual(self.fixture.framesTracker.listenersCount, 0, "Frames tracker listener should be removed")
    }

    func testReportDisplay_whenFinishingTransaction_shouldKeepSpanAndTransactionMeasurements() throws {
        // -- Arrange --
        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 7))
        let tracer = try fixture.getTracer()
        let sut = fixture.getSut(name: "UIViewController", waitForFullDisplay: true)
        XCTAssertTrue(sut.start(for: tracer))
        let initialSpan = try XCTUnwrap(sut.initialDisplaySpan as? SentrySpanInternal)
        let fullSpan = try XCTUnwrap(sut.fullDisplaySpan as? SentrySpanInternal)

        // -- Act --
        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 9))
        sut.reportInitialDisplay()
        fixture.displayLinkWrapper.normalFrame()
        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 10))
        sut.reportFullyDisplayed()
        fixture.displayLinkWrapper.normalFrame()
        tracer.finish()

        // -- Assert --
        let initialMeasurements = try XCTUnwrap(initialSpan.serialize()["measurements"] as? [String: [String: Any]])
        XCTAssertEqual(initialMeasurements["time_to_initial_display"]?["value"] as? NSNumber, 2_000)
        XCTAssertEqual(initialMeasurements["time_to_initial_display"]?["unit"] as? String, "millisecond")
        let fullMeasurements = try XCTUnwrap(fullSpan.serialize()["measurements"] as? [String: [String: Any]])
        XCTAssertEqual(fullMeasurements["time_to_full_display"]?["value"] as? NSNumber, 3_000)
        XCTAssertEqual(fullMeasurements["time_to_full_display"]?["unit"] as? String, "millisecond")
        assertMeasurement(tracer: tracer, name: "time_to_initial_display", duration: 2_000)
        assertMeasurement(tracer: tracer, name: "time_to_full_display", duration: 3_000)
    }

    private func assertMeasurement(
        tracer: SentryTracer,
        name: String,
        duration: TimeInterval,
        file: StaticString = #file,
        line: UInt = #line
    ) {
        XCTAssertEqual(tracer.measurements[name]?.value, NSNumber(value: duration), file: file, line: line)
        XCTAssertEqual(tracer.measurements[name]?.unit?.unit, "millisecond", file: file, line: line)
    }

    // MARK: - Weak span safety in finishCallback (issue #8012)

    func testFinishCallback_SpansAlreadyNil_DoesNotCrash() throws {
        let sut = fixture.getSut(name: "UIViewController", waitForFullDisplay: false)
        let tracer = try fixture.getTracer()

        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 7))
        XCTAssertTrue(sut.start(for: tracer))

        fixture.dateProvider.setDate(date: Date(timeIntervalSince1970: 8))
        sut.reportInitialDisplay()
        fixture.displayLinkWrapper.normalFrame()

        tracer.finish()
        XCTAssertTrue(tracer.isFinished)
    }

    #if os(iOS)
    func testReportInitialDisplay_whenNoPersistedLaunchProfile_shouldNotClearSessionConfiguration() throws {
        // -- Arrange --
        let options = Options()
        options.dsn = TestConstants.dsnForTestCase(type: SentryTimeToDisplayTrackerTest.self)
        options.tracesSampleRate = 1.0
        options.configureProfiling = {
            $0.profileAppStarts = true
            $0.sessionSampleRate = 1.0
            $0.lifecycle = .trace
        }
        sentry_configureContinuousProfiling(options)
        let sessionConfig = try XCTUnwrap(sentry_getProfileConfiguration())
        let sessionDecision = try XCTUnwrap(sessionConfig.profilerSessionSampleDecision as AnyObject?)
        XCTAssertFalse(sessionConfig.isProfilingThisLaunch)

        let sut = fixture.getSut(name: "UIViewController", waitForFullDisplay: false)
        let tracer = try fixture.getTracer()
        XCTAssertTrue(sut.start(for: tracer))

        // -- Act --
        sut.reportInitialDisplay()
        fixture.displayLinkWrapper.normalFrame()

        // -- Assert --
        let currentConfig = try XCTUnwrap(sentry_getProfileConfiguration())
        XCTAssertTrue(currentConfig === sessionConfig)
        XCTAssertTrue(currentConfig.profilerSessionSampleDecision as AnyObject === sessionDecision)
        XCTAssertFalse(sentry_isLaunchProfileCorrelatedToTraces())
    }

    func testReportFullyDisplayed_whenNoPersistedLaunchProfile_shouldNotClearSessionConfiguration() throws {
        // -- Arrange --
        let options = Options()
        options.dsn = TestConstants.dsnForTestCase(type: SentryTimeToDisplayTrackerTest.self)
        options.tracesSampleRate = 1.0
        options.configureProfiling = {
            $0.profileAppStarts = true
            $0.sessionSampleRate = 1.0
            $0.lifecycle = .trace
        }
        sentry_configureContinuousProfiling(options)
        let sessionConfig = try XCTUnwrap(sentry_getProfileConfiguration())
        let sessionDecision = try XCTUnwrap(sessionConfig.profilerSessionSampleDecision as AnyObject?)
        XCTAssertFalse(sessionConfig.isProfilingThisLaunch)

        let sut = fixture.getSut(name: "UIViewController", waitForFullDisplay: true)
        let tracer = try fixture.getTracer()
        XCTAssertTrue(sut.start(for: tracer))

        // -- Act --
        sut.reportInitialDisplay()
        fixture.displayLinkWrapper.normalFrame()
        sut.reportFullyDisplayed()
        fixture.displayLinkWrapper.normalFrame()

        // -- Assert --
        let currentConfig = try XCTUnwrap(sentry_getProfileConfiguration())
        XCTAssertTrue(currentConfig === sessionConfig)
        XCTAssertTrue(currentConfig.profilerSessionSampleDecision as AnyObject === sessionDecision)
        XCTAssertFalse(sentry_isLaunchProfileCorrelatedToTraces())
    }
    #endif // os(iOS)
}

#endif // os(iOS) || os(tvOS)
