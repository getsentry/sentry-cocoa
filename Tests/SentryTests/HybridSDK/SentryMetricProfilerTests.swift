#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
@_spi(Private) @testable import SentryTestUtils
import _SentryPrivate
import XCTest

#if os(iOS) || os(macOS)
final class SentryMetricProfilerTests: XCTestCase {
    private struct Fixture {
        let date = TestCurrentDateProvider()
        let system = TestSentrySystemWrapper()
        let dispatchFactory = TestDispatchFactory()
        let queue = TestSentryDispatchQueueWrapper()
        let client: TestClient
        let hub: SentryHubInternal

        init() throws {
            date.setDate(date: Date(timeIntervalSince1970: 1_000))
            let container = SentryDependencyContainer.sharedInstance()
            container.dateProvider = date
            container.dispatchQueueWrapper = queue
            container.dispatchFactory = dispatchFactory
            container.timerFactory = TestSentryNSTimerFactory(currentDateProvider: date)
            container.notificationCenterWrapper = TestNSNotificationCenterWrapper()
            system.overrides.cpuUsage = 10
            system.overrides.memoryFootprintBytes = 100
            system.overrides.cpuEnergyUsage = 100
            let backend = SentryProfilerSDKAdapter.shared.target as? SentryDefaultProfilerSDKBackend
            XCTAssertNotNil(backend)
            backend?.systemWrapper = system
            let options = Options()
            options.dsn = TestConstants.dsnForTestCase(type: SentryMetricProfilerTests.self)
            client = try XCTUnwrap(TestClient(options: options))
            hub = SentryHubInternal(client: client, andScope: Scope())
            SentrySDKInternal.setCurrentHub(hub)
        }
    }

    private var fixture: Fixture!

    override func setUpWithError() throws {
        try super.setUpWithError()
        fixture = try Fixture()
    }

    override func tearDown() {
        // These tests replace process-wide SDK and profiling dependencies.
        // swiftlint:disable:next avoid_clear_test_state
        clearTestState()
        super.tearDown()
    }

    func testRecordMetrics_whenValuesChange_shouldSerializeEveryValueWithEpochSeconds() throws {
        // -- Arrange --
        let profiler = SentryMetricProfiler(mode: .continuous)
        fixture.date.advance(by: 0.125)
        fixture.system.overrides.cpuUsage = 12.5
        profiler.recordMetrics()
        fixture.date.advance(by: 1.25)
        fixture.system.overrides.cpuUsage = 23.25
        fixture.system.overrides.memoryFootprintBytes = 200
        fixture.system.overrides.cpuEnergyUsage = 110
        profiler.recordMetrics()
        fixture.date.advance(by: 0.5)
        fixture.system.overrides.cpuUsage = 0
        fixture.system.overrides.memoryFootprintBytes = 300
        fixture.system.overrides.cpuEnergyUsage = 130

        // -- Act --
        profiler.recordMetrics()
        let metrics = serializeContinuousProfileMetrics(profiler.copyData())

        // -- Assert --
        try assertMetric(metrics, key: "cpu_usage", unit: "percent", values: [12.5, 23.25, 0], timestamps: [1_000.125, 1_001.375, 1_001.875])
        try assertMetric(metrics, key: "memory_footprint", unit: "byte", values: [100, 200, 300], timestamps: [1_000.125, 1_001.375, 1_001.875])
#if arch(arm) || arch(arm64)
        try assertMetric(metrics, key: "cpu_energy_usage", unit: "nanojoule", values: [10, 20], timestamps: [1_001.375, 1_001.875])
#else
        XCTAssertNil(metrics["cpu_energy_usage"])
#endif
    }

    func testSerializeTraceMetrics_whenReadingsStraddleBoundaries_shouldIncludeBoundsAndNormalizeTime() throws {
        // -- Arrange --
        let profiler = SentryMetricProfiler(mode: .trace)
        for value in 0...4 {
            fixture.system.overrides.cpuUsage = NSNumber(value: Double(value) / 4)
            fixture.system.overrides.memoryFootprintBytes = NSNumber(value: value * 100)
            fixture.system.overrides.cpuEnergyUsage = NSNumber(value: value * value)
            profiler.recordMetrics()
            fixture.date.advanceBy(nanoseconds: 1)
        }

        // -- Act --
        let metrics = profiler.serializeTraceProfileMetricsBetween(1, and: 3)
        let outside = profiler.serializeTraceProfileMetricsBetween(10, and: 20)

        // -- Assert --
        for (key, unit, expected) in [("cpu_usage", "percent", [0.25, 0.5, 0.75]), ("memory_footprint", "byte", [100.0, 200.0, 300.0])] {
            let metric = try XCTUnwrap(metrics[key] as? [String: Any])
            XCTAssertEqual(metric["unit"] as? String, unit)
            let values = try XCTUnwrap(metric["values"] as? [[String: Any]])
            XCTAssertEqual(values.compactMap { $0["value"] as? Double }, expected)
            XCTAssertEqual(values.compactMap { $0["elapsed_since_start_ns"] as? String }, ["0", "1", "2"])
        }
#if arch(arm) || arch(arm64)
        let energy = try XCTUnwrap(metrics["cpu_energy_usage"] as? [String: Any])
        XCTAssertEqual(energy["unit"] as? String, "nanojoule")
        let energyValues = try XCTUnwrap(energy["values"] as? [[String: Any]])
        XCTAssertEqual(energyValues.compactMap { $0["value"] as? Int }, [1, 3, 5])
        XCTAssertEqual(energyValues.compactMap { $0["elapsed_since_start_ns"] as? String }, ["0", "1", "2"])
#endif
        XCTAssertEqual(outside.count, 0)
    }

    func testRecordMetrics_whenOneReadFails_shouldPreserveOtherMetricsAndRecover() throws {
        var failingMetrics = ["cpu_usage", "memory_footprint"]
#if arch(arm) || arch(arm64)
        failingMetrics.append("cpu_energy_usage")
#endif
        for failingMetric in failingMetrics {
            // -- Arrange --
            let profiler = SentryMetricProfiler(mode: .continuous)
            profiler.recordMetrics()
            profiler.clear()
            let error = NSError(domain: "metric-test", code: 1)
            fixture.system.overrides.cpuUsageError = failingMetric == "cpu_usage" ? error : nil
            fixture.system.overrides.memoryFootprintError = failingMetric == "memory_footprint" ? error : nil
            fixture.system.overrides.cpuEnergyUsageError = failingMetric == "cpu_energy_usage" ? error : nil
            fixture.system.overrides.cpuUsage = 20
            fixture.system.overrides.memoryFootprintBytes = 200
            fixture.system.overrides.cpuEnergyUsage = 110
            let start = fixture.date.date().timeIntervalSince1970
            fixture.date.advance(by: 1)

            // -- Act --
            profiler.recordMetrics()
            fixture.system.overrides.cpuUsageError = nil
            fixture.system.overrides.memoryFootprintError = nil
            fixture.system.overrides.cpuEnergyUsageError = nil
            fixture.system.overrides.cpuUsage = 30
            fixture.system.overrides.memoryFootprintBytes = 300
            fixture.system.overrides.cpuEnergyUsage = 130
            fixture.date.advance(by: 1)
            profiler.recordMetrics()
            let metrics = serializeContinuousProfileMetrics(profiler.copyData())

            // -- Assert --
            try assertMetric(metrics, key: "cpu_usage", unit: "percent",
                             values: failingMetric == "cpu_usage" ? [30] : [20, 30],
                             timestamps: failingMetric == "cpu_usage" ? [start + 2] : [start + 1, start + 2])
            try assertMetric(metrics, key: "memory_footprint", unit: "byte",
                             values: failingMetric == "memory_footprint" ? [300] : [200, 300],
                             timestamps: failingMetric == "memory_footprint" ? [start + 2] : [start + 1, start + 2])
#if arch(arm) || arch(arm64)
            try assertMetric(metrics, key: "cpu_energy_usage", unit: "nanojoule",
                             values: failingMetric == "cpu_energy_usage" ? [30] : [10, 20],
                             timestamps: failingMetric == "cpu_energy_usage" ? [start + 2] : [start + 1, start + 2])
#endif
            fixture.system.overrides.cpuEnergyUsage = 100
        }
    }

#if os(iOS) && !SENTRY_NO_UI_FRAMEWORK
    func testTransmitChunk_whenUsingNativeFrames_shouldResetOnlyProfilingData() throws {
        // -- Arrange --
        try startFrameProfiling()
        defer { SentryContinuousProfiler.stopTimerAndCleanup() }
        let tracker = SentryDependencyContainer.sharedInstance().framesTracker
        tracker.frameSource(didMeasureFrameRate: 60, at: 0)
        tracker.frameSource(didMeasureFrameRate: 60, at: 1)
        fixture.date.advance(by: 0.125)
        tracker.frameSource(didDelayFrameFrom: 0, to: 50_000_000, duration: 0.05)

        // -- Act --
        let first = try transmitMeasurements()
        fixture.date.advance(by: 1)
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
        fixture.date.advance(by: 2)

        // -- Act --
        api.recordFrameMeasurements(slowFrames: [(1_000.125, 35_000_000)], frozenFrames: [])
        api.recordFrameMeasurements(slowFrames: [], frozenFrames: [(1_001.5, 850_000_000)])
        let first = try transmitMeasurements()
        fixture.date.advance(by: 1)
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
        fixture.date.advance(by: 1)
        api.recordFrameMeasurements(slowFrames: [(1_000.125, 35_000_000)], frozenFrames: [])
        api.useCustomFrameMeasurements = true // Re-enabling must preserve the pending batch.
        api.recordFrameMeasurements(slowFrames: [(1_000.5, 45_000_000)], frozenFrames: [])

        // -- Act --
        let first = try transmitMeasurements()
        fixture.date.advance(by: 1)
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
        fixture.date.advance(by: 1)
        api.recordFrameMeasurements(slowFrames: [(1_000.5, 20_000_000)], frozenFrames: [])
        SentryContinuousProfiler.stopTimerAndCleanup()
        SentryContinuousProfiler.start()
        fixture.date.advance(by: 1)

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
        let client = fixture.client
        let count = client.captureEnvelopeInvocations.count
        SentryContinuousProfiler.transmitChunkEnvelope()
        XCTAssertEqual(client.captureEnvelopeInvocations.count, count + 1)
        let item = try XCTUnwrap(client.captureEnvelopeInvocations.last?.items.first)
        let chunk = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(item.data)) as? [String: Any])
        return chunk["measurements"] as? [String: Any] ?? [:]
    }

    func testTransmitChunk_whenMetricsArriveAfterSnapshot_shouldKeepThemForNextChunk() throws {
        if sentry_threadSanitizerIsPresent() {
            throw XCTSkip("Native profiling is disabled when Thread Sanitizer is attached.")
        }
        // -- Arrange --
        SentryContinuousProfiler.start()
        defer { SentryContinuousProfiler.stopTimerAndCleanup() }
        let profiler = try XCTUnwrap(SentryContinuousProfiler.profiler())
        profiler.metricProfiler.stop()
        let metrics = MetricsAfterSnapshotProfiler(mode: .continuous)
        profiler.metricProfiler = metrics
        metrics.recordMetrics()
        let fixture = try XCTUnwrap(self.fixture)
        metrics.afterSnapshot = { [fixture, weak metrics] in
            fixture.date.advance(by: 1)
            fixture.system.overrides.cpuUsage = 20
            fixture.system.overrides.memoryFootprintBytes = 200
            fixture.system.overrides.cpuEnergyUsage = 110
            metrics?.recordMetrics()
        }

        // -- Act --
        SentryContinuousProfiler.transmitChunkEnvelope()
        SentryContinuousProfiler.transmitChunkEnvelope()

        // -- Assert --
        let chunks = try fixture.client.captureEnvelopeInvocations.invocations.map { envelope in
            let item = try XCTUnwrap(envelope.items.first)
            let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(item.data)) as? [String: Any])
            return try XCTUnwrap(payload["measurements"] as? [String: Any])
        }
        XCTAssertEqual(chunks.count, 2)
        try assertMetric(XCTUnwrap(chunks.element(at: 0)), key: "cpu_usage", unit: "percent", values: [10], timestamps: [1_000])
        try assertMetric(XCTUnwrap(chunks.element(at: 1)), key: "cpu_usage", unit: "percent", values: [20], timestamps: [1_001])
        try assertMetric(XCTUnwrap(chunks.element(at: 1)), key: "memory_footprint", unit: "byte", values: [200], timestamps: [1_001])
#if arch(arm) || arch(arm64)
        try assertMetric(XCTUnwrap(chunks.element(at: 1)), key: "cpu_energy_usage", unit: "nanojoule", values: [10], timestamps: [1_001])
#endif
    }

    /**
     Given a metrics producer and a concurrent chunk drainer,
     when recordings overlap snapshot/reset operations,
     then every CPU, memory, and energy reading belongs to exactly one snapshot.
     */
    func testCopyAndClear_whenRecordingConcurrently_shouldPreserveEveryReadingExactlyOnce() throws {
        // -- Arrange --
        let profiler = SentryMetricProfiler(mode: .continuous)
        var snapshots: [[AnyHashable: Any]] = []

        // -- Act --
        DispatchQueue.concurrentPerform(iterations: 2) { worker in
            for _ in 0..<200 {
                if worker == 0 {
                    profiler.recordMetrics()
                } else {
                    snapshots.append(profiler.copyAndClearData())
                }
            }
        }
        snapshots.append(profiler.copyAndClearData())
        let serialized = snapshots.map { serializeContinuousProfileMetrics($0) }

        // -- Assert --
        for (key, expectedValue) in [("cpu_usage", 10), ("memory_footprint", 100)] {
            let readings = serialized.flatMap { metrics in
                (metrics[key] as? [String: Any])?["values"] as? [[String: Any]] ?? []
            }
            XCTAssertEqual(readings.count, 200)
            XCTAssertEqual(readings.compactMap { $0["value"] as? Int }, Array(repeating: expectedValue, count: 200))
            XCTAssertEqual(readings.compactMap { $0["timestamp"] as? TimeInterval }, Array(repeating: 1_000, count: 200))
        }
#if arch(arm) || arch(arm64)
        let energy = serialized.flatMap { metrics in
            (metrics["cpu_energy_usage"] as? [String: Any])?["values"] as? [[String: Any]] ?? []
        }
        XCTAssertEqual(energy.count, 199)
        XCTAssertEqual(energy.compactMap { $0["value"] as? Int }, Array(repeating: 0, count: 199))
        XCTAssertEqual(energy.compactMap { $0["timestamp"] as? TimeInterval }, Array(repeating: 1_000, count: 199))
#endif
    }

    func testCopyAndClear_whenChunkContainsOneMinuteOfMetrics_shouldMeasureWallClockTime() throws {
        // -- Arrange --
        let options = XCTMeasureOptions.default
        options.invocationOptions = [.manuallyStart, .manuallyStop]

        measure(metrics: [XCTClockMetric()], options: options) { [self] in
            let profiler = SentryMetricProfiler(mode: .continuous)
            // Release setup temporaries before measuring the snapshot/reset operation.
            autoreleasepool {
                for _ in 0..<600 {
                    profiler.recordMetrics()
                    fixture.date.advance(by: 0.1)
                }
            }

            // -- Act --
            startMeasuring()
            let snapshot = profiler.copyAndClearData()
            stopMeasuring()

            // -- Assert --
            let metrics = serializeContinuousProfileMetrics(snapshot)
            for key in ["cpu_usage", "memory_footprint"] {
                let metric = metrics[key] as? [String: Any]
                XCTAssertEqual((metric?["values"] as? [Any])?.count, 600)
            }
#if arch(arm) || arch(arm64)
            let energy = metrics["cpu_energy_usage"] as? [String: Any]
            XCTAssertEqual((energy?["values"] as? [Any])?.count, 599)
#endif
            XCTAssertTrue(serializeContinuousProfileMetrics(profiler.copyData()).isEmpty)
        }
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

// Inject a real metric recording after the snapshot lock is released.
private final class MetricsAfterSnapshotProfiler: SentryMetricProfiler {
    var afterSnapshot: (() -> Void)?

    override func copyData() -> [AnyHashable: Any] {
        let snapshot = super.copyData()
        recordPendingMetrics()
        return snapshot
    }

    override func copyAndClearData() -> [AnyHashable: Any] {
        let snapshot = super.copyAndClearData()
        recordPendingMetrics()
        return snapshot
    }

    private func recordPendingMetrics() {
        let callback = afterSnapshot
        afterSnapshot = nil
        callback?()
    }
}
#endif // os(iOS) || os(macOS)
