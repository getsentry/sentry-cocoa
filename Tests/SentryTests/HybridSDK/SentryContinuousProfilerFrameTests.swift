#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
@_spi(Private) @testable import SentryTestUtils
import _SentryPrivate
import XCTest

#if os(iOS) || os(macOS)
final class SentryContinuousProfilerFrameTests: XCTestCase {
    private let date = TestCurrentDateProvider()
    private var client: TestClient?

    override func setUpWithError() throws {
        try super.setUpWithError()
        date.setDate(date: Date(timeIntervalSince1970: 1_000))
        let container = SentryDependencyContainer.sharedInstance()
        container.dateProvider = date
        container.dispatchQueueWrapper = TestSentryDispatchQueueWrapper()
        container.dispatchFactory = TestDispatchFactory()
        container.timerFactory = TestSentryNSTimerFactory(currentDateProvider: date)
        container.notificationCenterWrapper = TestNSNotificationCenterWrapper()

        let options = Options()
        options.dsn = TestConstants.dsnForTestCase(type: Self.self)
        let client = try XCTUnwrap(TestClient(options: options))
        self.client = client
        SentrySDKInternal.setCurrentHub(SentryHubInternal(client: client, andScope: Scope()))
    }

    override func tearDown() {
        // swiftlint:disable:next avoid_clear_test_state - Restores the process-wide hub and profiling dependencies.
        clearTestState()
        super.tearDown()
    }

#if os(iOS) && !SENTRY_NO_UI_FRAMEWORK
    func testTransmitChunk_whenUsingNativeFrames_shouldResetOnlyProfilingData() throws {
        // -- Arrange --
        try startFrameProfiling()
        defer { SentryContinuousProfiler.stopTimerAndCleanup() }
        let tracker = SentryDependencyContainer.sharedInstance().framesTracker
        tracker.frameSource(didMeasureFrameRate: 60, at: 0)
        tracker.frameSource(didMeasureFrameRate: 60, at: 1)
        date.advance(by: 0.125)
        tracker.frameSource(didDelayFrameFrom: 0, to: 50_000_000, duration: 0.05)

        // -- Act --
        let first = try transmitMeasurements()
        date.advance(by: 1)
        tracker.frameSource(didMeasureFrameRate: 60, at: 50_000_000)
        tracker.frameSource(didDelayFrameFrom: 50_000_000, to: 950_000_000, duration: 0.9)
        let second = try transmitMeasurements()

        // -- Assert --
        try assertMetric(first, key: "slow_frame_renders", unit: "nanosecond", values: [50_000_000], timestamps: [1_000.125])
        try assertMetric(first, key: "screen_frame_rates", unit: "hz", values: [60], timestamps: [1_000])
        XCTAssertNil(first["frozen_frame_renders"])
        XCTAssertNil(second["slow_frame_renders"])
        try assertMetric(second, key: "frozen_frame_renders", unit: "nanosecond", values: [900_000_000], timestamps: [1_001.125])
        try assertMetric(second, key: "screen_frame_rates", unit: "hz", values: [60], timestamps: [1_001.125])
        XCTAssertEqual(tracker.currentFrames().slow, 1)
        XCTAssertEqual(tracker.currentFrames().frozen, 1)
    }

    func testTransmitChunk_whenUsingCustomFrames_shouldReplaceOnlyNativeProfileMeasurements() throws {
        // -- Arrange --
        try startFrameProfiling()
        defer { SentryContinuousProfiler.stopTimerAndCleanup() }
        let api = SentrySDK.internal.profiling
        api.useCustomFrameMeasurements = true
        defer { api.useCustomFrameMeasurements = false }
        let tracker = SentryDependencyContainer.sharedInstance().framesTracker
        tracker.frameSource(didMeasureFrameRate: 60, at: 0)
        tracker.frameSource(didDelayFrameFrom: 0, to: 50_000_000, duration: 0.05)
        date.advance(by: 2)

        // -- Act --
        api.recordFrameMeasurements(slowFrames: [(1_000.125, 35_000_000)], frozenFrames: [])
        api.recordFrameMeasurements(slowFrames: [], frozenFrames: [(1_001.5, 850_000_000)])
        let first = try transmitMeasurements()
        date.advance(by: 1)
        tracker.frameSource(didDelayFrameFrom: 50_000_000, to: 950_000_000, duration: 0.9)
        api.recordFrameMeasurements(slowFrames: [(1_001.75, 50_000_000)], frozenFrames: [])
        let second = try transmitMeasurements()

        // -- Assert --
        try assertMetric(first, key: "slow_frame_renders", unit: "nanosecond", values: [35_000_000], timestamps: [1_000.125])
        try assertMetric(first, key: "frozen_frame_renders", unit: "nanosecond", values: [850_000_000], timestamps: [1_001.5])
        XCTAssertNil(first["screen_frame_rates"])
        XCTAssertEqual(tracker.currentFrames().slow, 1)
        XCTAssertEqual(tracker.currentFrames().frozen, 1)
        XCTAssertNil(second["slow_frame_renders"])
        XCTAssertNil(second["frozen_frame_renders"])
        XCTAssertNil(second["screen_frame_rates"])
    }

    func testTransmitChunk_whenCustomFramesDisabled_shouldUseNativeFrames() throws {
        // -- Arrange --
        try startFrameProfiling()
        defer { SentryContinuousProfiler.stopTimerAndCleanup() }
        let api = SentrySDK.internal.profiling
        XCTAssertFalse(api.useCustomFrameMeasurements)
        api.useCustomFrameMeasurements = true
        api.recordFrameMeasurements(slowFrames: [(1_000, 30_000_000)], frozenFrames: [])
        api.useCustomFrameMeasurements = false
        api.recordFrameMeasurements(slowFrames: [(1_000, 40_000_000)], frozenFrames: [])
        let tracker = SentryDependencyContainer.sharedInstance().framesTracker
        tracker.frameSource(didMeasureFrameRate: 60, at: 0)
        tracker.frameSource(didDelayFrameFrom: 0, to: 50_000_000, duration: 0.05)

        // -- Act --
        let measurements = try transmitMeasurements()

        // -- Assert --
        try assertMetric(measurements, key: "slow_frame_renders", unit: "nanosecond", values: [50_000_000], timestamps: [1_000])
        try assertMetric(measurements, key: "screen_frame_rates", unit: "hz", values: [60], timestamps: [1_000])
    }

#endif

    func testTransmitChunk_whenBatchesSpanChunkBoundary_shouldDrainOnlyCurrentFrames() throws {
        // -- Arrange --
        let api = SentrySDK.internal.profiling
        api.useCustomFrameMeasurements = true
        defer { api.useCustomFrameMeasurements = false }
        try startFrameProfiling()
        defer { SentryContinuousProfiler.stopTimerAndCleanup() }
        date.advance(by: 1)
        api.recordFrameMeasurements(slowFrames: [(1_000.125, 35_000_000)], frozenFrames: [])
        api.useCustomFrameMeasurements = true // Re-enabling must preserve the pending batch.
        api.recordFrameMeasurements(slowFrames: [(1_000.5, 45_000_000)], frozenFrames: [])

        // -- Act --
        let first = try transmitMeasurements()
        date.advance(by: 1)
        api.recordFrameMeasurements(slowFrames: [(1_000.75, 50_000_000)], frozenFrames: [(1_001.875, 800_000_000)])
        let second = try transmitMeasurements()

        // -- Assert --
        try assertMetric(first, key: "slow_frame_renders", unit: "nanosecond", values: [35_000_000, 45_000_000], timestamps: [1_000.125, 1_000.5])
        XCTAssertNil(first["frozen_frame_renders"])
        XCTAssertNil(second["slow_frame_renders"])
        try assertMetric(second, key: "frozen_frame_renders", unit: "nanosecond", values: [800_000_000], timestamps: [1_001.875])
        XCTAssertNil(second["screen_frame_rates"])
    }

    func testRecordFrameMeasurements_whenInactive_shouldSkipBatchUntilProfilingStarts() throws {
        // -- Arrange --
        let api = SentrySDK.internal.profiling
        api.useCustomFrameMeasurements = true
        defer { api.useCustomFrameMeasurements = false }

        // -- Act --
        SentryContinuousProfiler.recordFrameMeasurements(slowCount: 1, frozenCount: 1) { _, _ in
            XCTFail("An inactive profiler should not read the batch")
            return SentryCustomProfileFrame(endTimestamp: 1_000, durationNanoseconds: 30_000_000)
        }
        try startFrameProfiling()
        defer { SentryContinuousProfiler.stopTimerAndCleanup() }
        api.recordFrameMeasurements(slowFrames: [(1_000, 40_000_000)], frozenFrames: [])
        let first = try transmitMeasurements()

        // -- Assert --
        try assertMetric(first, key: "slow_frame_renders", unit: "nanosecond", values: [40_000_000], timestamps: [1_000])
    }

    func testTransmitChunk_whenBatchExceedsCapacity_shouldCountOnlyAcceptedFrames() throws {
        // -- Arrange --
        let api = SentrySDK.internal.profiling
        api.useCustomFrameMeasurements = true
        defer { api.useCustomFrameMeasurements = false }
        try startFrameProfiling()
        defer { SentryContinuousProfiler.stopTimerAndCleanup() }
        let stale = Array(repeating: (999.0, UInt64(10)), count: 10_000)
        let frames = Array(repeating: (1_000.0, UInt64(30_000_000)), count: 8_193)

        // -- Act --
        api.recordFrameMeasurements(slowFrames: stale + frames, frozenFrames: [(1_000, 800_000_000)])
        SentryContinuousProfiler.recordFrameMeasurements(slowCount: 1, frozenCount: 0) { _, _ in
            XCTFail("A full buffer should skip conversion")
            return SentryCustomProfileFrame(endTimestamp: 1_000, durationNanoseconds: 30_000_000)
        }
        let measurements = try transmitMeasurements()

        // -- Assert --
        let slow = try XCTUnwrap(measurements["slow_frame_renders"] as? [String: Any])
        XCTAssertEqual((slow["values"] as? [[String: Any]])?.count, 8_192)
        try assertMetric(measurements, key: "frozen_frame_renders", unit: "nanosecond", values: [800_000_000], timestamps: [1_000])
    }

    func testTransmitChunk_whenFramesAreInvalidOrOutsideChunk_shouldIgnoreThem() throws {
        // -- Arrange --
        let api = SentrySDK.internal.profiling
        api.useCustomFrameMeasurements = true
        defer { api.useCustomFrameMeasurements = false }
        try startFrameProfiling()
        defer { SentryContinuousProfiler.stopTimerAndCleanup() }
        date.advance(by: 1)
        api.recordFrameMeasurements(slowFrames: [(1_000.5, 20_000_000)], frozenFrames: [])
        SentryContinuousProfiler.stopTimerAndCleanup()
        SentryContinuousProfiler.start()
        date.advance(by: 1)

        // -- Act --
        api.recordFrameMeasurements(
            slowFrames: [(1_000.5, 10), (.nan, 10), (.infinity, 20), (1_001.5, 0), (1_003, 20)],
            frozenFrames: [(1_001.75, 900_000_000)]
        )
        let measurements = try transmitMeasurements()

        // -- Assert --
        XCTAssertNil(measurements["slow_frame_renders"])
        try assertMetric(measurements, key: "frozen_frame_renders", unit: "nanosecond", values: [900_000_000], timestamps: [1_001.75])
    }

    func testClose_whenUsingCustomFrames_shouldRestoreDefaultForNextSDK() {
        // -- Arrange --
        SentrySDK.internal.profiling.useCustomFrameMeasurements = true

        // -- Act --
        SentrySDK.close()

        // -- Assert --
        XCTAssertFalse(SentrySDK.internal.profiling.useCustomFrameMeasurements)
    }

    private func startFrameProfiling() throws {
        if sentry_threadSanitizerIsPresent() {
            throw XCTSkip("Native profiling is disabled when Thread Sanitizer is attached.")
        }
        SentryContinuousProfiler.start()
        XCTAssertTrue(SentryContinuousProfiler.isCurrentlyProfiling())
    }

    private func transmitMeasurements() throws -> [String: Any] {
        let client = try XCTUnwrap(self.client)
        let count = client.captureEnvelopeInvocations.count
        SentryContinuousProfiler.transmitChunkEnvelope()
        XCTAssertEqual(client.captureEnvelopeInvocations.count, count + 1)
        let item = try XCTUnwrap(client.captureEnvelopeInvocations.last?.items.first)
        let chunk = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(item.data)) as? [String: Any])
        return chunk["measurements"] as? [String: Any] ?? [:]
    }

    private func assertMetric(_ metrics: [String: Any], key: String, unit: String, values: [Double], timestamps: [TimeInterval], file: StaticString = #filePath, line: UInt = #line) throws {
        let metric = try XCTUnwrap(metrics[key] as? [String: Any], file: file, line: line)
        XCTAssertEqual(metric["unit"] as? String, unit, file: file, line: line)
        let readings = try XCTUnwrap(metric["values"] as? [[String: Any]], file: file, line: line)
        XCTAssertEqual(readings.count, values.count, file: file, line: line)
        XCTAssertEqual(readings.compactMap { $0["value"] as? Double }, values, file: file, line: line)
        XCTAssertEqual(readings.compactMap { $0["timestamp"] as? TimeInterval }, timestamps, file: file, line: line)
    }
}
#endif
