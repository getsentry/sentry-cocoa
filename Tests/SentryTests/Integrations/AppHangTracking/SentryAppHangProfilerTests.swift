@_spi(Private) import SentryTestUtils
#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import XCTest

final class SentryAppHangProfilerTests: XCTestCase {
    func testObserve_whenSamplingStarts_shouldSampleAtIntervalAndStopAtDurationLimit() throws {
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
        let fixture = Fixture()
        let profiler = fixture.makeProfiler()
        fixture.date.setSystemUptime(20)

        // -- Act and assert --
        profiler.observe(episode(.ongoing, sampling: false, reporting: false))
        XCTAssertEqual(fixture.inspector.captures, 0)
        profiler.observe(episode(.ongoing, sampling: true, reporting: false))
        XCTAssertEqual(fixture.inspector.captures, 1)
        XCTAssertEqual(try XCTUnwrap(fixture.queue.dispatchAfterWorkItemInvocations.last).interval, 0.25)
        fixture.date.setSystemUptime(20.25)
        fixture.queue.invokeLastDispatchAfterWorkItem()
        XCTAssertEqual(fixture.inspector.captures, 2)
        fixture.date.setSystemUptime(20.5)
        fixture.queue.invokeLastDispatchAfterWorkItem()
        XCTAssertEqual(fixture.inspector.captures, 2)

        profiler.observe(episode(.ongoing, sampling: true, reporting: true))
        XCTAssertEqual(fixture.inspector.captures, 2)
        profiler.observe(episode(.recovered, sampling: true, reporting: true))
        let payload = try XCTUnwrap(fixture.results.first).get()
        XCTAssertEqual(payload.nodes.first?.sampleCount, 2)
        XCTAssertEqual(logOutput.loggedMessages.filter { $0.contains("sampling reached its duration limit") }.count, 1)
    }

    func testObserve_whenCaptureTakesTime_shouldScheduleFromPreviousSampleStart() throws {
        // -- Arrange --
        let fixture = Fixture()
        let profiler = fixture.makeProfiler()
        fixture.date.setSystemUptime(20)
        fixture.inspector.onCapture = { [date = fixture.date] in date.setSystemUptime(20.125) }

        // -- Act --
        profiler.observe(episode(.ongoing, sampling: true, reporting: false))

        // -- Assert --
        let scheduledSample = try XCTUnwrap(fixture.queue.dispatchAfterWorkItemInvocations.last)
        XCTAssertEqual(scheduledSample.interval, 0.125)
    }

    func testObserve_whenHangRecoversBelowReportingThreshold_shouldDiscardSamples() {
        // -- Arrange --
        let fixture = Fixture()
        let profiler = fixture.makeProfiler()
        profiler.observe(episode(.ongoing, sampling: true, reporting: false))

        // -- Act --
        profiler.observe(episode(.recovered, sampling: true, reporting: false))
        fixture.queue.invokeLastDispatchAfterWorkItem()

        // -- Assert --
        XCTAssertEqual(fixture.inspector.captures, 1)
        XCTAssertTrue(fixture.results.isEmpty)
    }

    func testObserve_whenInterrupted_shouldStopAndPreservePartialDiagnostics() throws {
        // -- Arrange --
        let fixture = Fixture()
        let profiler = fixture.makeProfiler()
        profiler.observe(episode(.ongoing, sampling: true, reporting: true))

        // -- Act --
        profiler.stop()
        fixture.queue.invokeLastDispatchAfterWorkItem()
        profiler.observe(episode(.interrupted, sampling: true, reporting: true))

        // -- Assert --
        XCTAssertEqual(fixture.inspector.captures, 1)
        let payload = try XCTUnwrap(fixture.results.first).get()
        XCTAssertEqual(payload.nodes.map(\.sampleCount), [1])
    }

    func testObserve_whenSnapshotFails_shouldRetryAtNextInterval() throws {
        // -- Arrange --
        let fixture = Fixture()
        let profiler = fixture.makeProfiler()
        fixture.inspector.allThreads = []
        profiler.observe(episode(.ongoing, sampling: true, reporting: false))

        // -- Act --
        fixture.inspector.allThreads = [fixture.mainThread]
        fixture.date.setSystemUptime(0.25)
        fixture.queue.invokeLastDispatchAfterWorkItem()
        profiler.observe(episode(.recovered, sampling: true, reporting: true))

        // -- Assert --
        XCTAssertEqual(fixture.inspector.captures, 2)
        let payload = try XCTUnwrap(fixture.results.first).get()
        XCTAssertEqual(payload.nodes.map(\.sampleCount), [1])
    }

    func testObserve_whenReportable_shouldPersistUnresolvedAndRecordRecoveryBeforeHandoff() throws {
        // -- Arrange --
        let fixture = Fixture()
        let options = Options()
        options.dsn = "https://test@example.invalid/1"
        options.cacheDirectoryPath = NSTemporaryDirectory().appending(UUID().uuidString)
        let files = try SentryFileManager(options: options, dateProvider: fixture.date, dispatchQueueWrapper: fixture.queue)
        defer { files.deleteAllFolders() }
        let store = SentryAppHangStore(fileManager: files, runId: SentryCurrentRun().id)
        let persistence = SentryAppHangProfiler.Persistence(store: store) {
            .init(release: "example@1", environment: nil, dist: nil, scope: nil, crashHandlerEnabled: true)
        }
        let onHandoff = Invocations<SentryAppHangRecord.State>()
        let profiler = SentryAppHangProfiler(interval: 0.25, maxDuration: 10, dependencies: fixture, queue: fixture.queue, persistence: persistence) { _, _ in
            do {
                let data = try files.readData(fromPath: store.recordPath)
                let record = try PropertyListDecoder().decode(SentryAppHangRecord.self, from: data)
                onHandoff.record(record.state)
            } catch {
                XCTFail("Expected a persisted episode before handoff: \(error)")
            }
        }
        let id = UUID()

        // -- Act and assert --
        profiler.observe(.init(id: id, duration: .milliseconds(250), isSamplingEligible: true, isReportingEligible: false, outcome: .ongoing))
        XCTAssertThrowsError(try files.readData(fromPath: store.recordPath))
        profiler.observe(.init(id: id, duration: .seconds(1), isSamplingEligible: true, isReportingEligible: true, outcome: .ongoing))
        let unresolved = try PropertyListDecoder().decode(SentryAppHangRecord.self, from: files.readData(fromPath: store.recordPath))
        XCTAssertEqual(unresolved.state, .unresolved)
        XCTAssertTrue(onHandoff.isEmpty)

        profiler.observe(.init(id: id, duration: .seconds(2), isSamplingEligible: true, isReportingEligible: true, outcome: .recovered))
        XCTAssertEqual(onHandoff.first, .recovered)
    }

    func testObserve_whenEverySnapshotFails_shouldExposeMissingDiagnostic() throws {
        // -- Arrange --
        let fixture = Fixture()
        let profiler = fixture.makeProfiler()
        fixture.inspector.allThreads = []
        profiler.observe(episode(.ongoing, sampling: true, reporting: true))

        // -- Act --
        profiler.observe(episode(.recovered, sampling: true, reporting: true))

        // -- Assert --
        guard case .failure(.missingMainThread) = try XCTUnwrap(fixture.results.first) else {
            return XCTFail("Expected a missing main-thread diagnostic")
        }
    }

    private func episode(_ outcome: SentryAppHangEpisode.Outcome, sampling: Bool, reporting: Bool) -> SentryAppHangEpisode {
        .init(duration: .seconds(1), isSamplingEligible: sampling, isReportingEligible: reporting, outcome: outcome)
    }

    private final class Fixture: ThreadInspectorProvider, DebugImageProvider, DateProviderProvider {
        let inspector = CountingThreadInspector(options: nil)
        var threadInspector: SentryThreadInspector { inspector }
        let debugImageProvider = SentryDebugImageProvider()
        let date = TestCurrentDateProvider()
        var dateProvider: SentryCurrentDateProvider { date }
        let queue = TestSentryDispatchQueueWrapper()
        let results = Invocations<SentryAppHangProfiler.Diagnostic>()
        let mainThread = SentryThread(threadId: 0)

        init() {
            date.setSystemUptime(0)
            mainThread.isMain = true
            let frame = Frame()
            frame.instructionAddress = "0x1000"
            mainThread.stacktrace = SentryStacktrace(frames: [frame], registers: [:])
            inspector.allThreads = [mainThread]
        }

        func makeProfiler() -> SentryAppHangProfiler {
            SentryAppHangProfiler(interval: 0.25, maxDuration: 0.5, dependencies: self, queue: queue) { [results] _, result in
                results.record(result)
            }
        }
    }

    private final class CountingThreadInspector: TestThreadInspector {
        var captures = 0
        var onCapture: (() -> Void)?

        override func getCurrentThreadsWithStackTrace() -> [SentryThread] {
            captures += 1
            onCapture?()
            return super.getCurrentThreadsWithStackTrace()
        }
    }
}
