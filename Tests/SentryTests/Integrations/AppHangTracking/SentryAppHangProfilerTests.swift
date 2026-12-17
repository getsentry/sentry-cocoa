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

    func testObserve_whenRecoveryPrecedesQueuedCapture_shouldSampleOnlyTheNextHang() throws {
        // -- Arrange --
        let fixture = Fixture()
        let profiler = fixture.makeProfiler()
        fixture.queue.dispatchAsyncExecutesBlock = false
        profiler.observe(episode(.ongoing, sampling: true, reporting: true))
        profiler.observe(episode(.recovered, sampling: true, reporting: true))
        profiler.observe(episode(.ongoing, sampling: true, reporting: true))

        // -- Act --
        fixture.queue.dispatchAsyncInvocations.invocations.forEach { $0() }
        fixture.queue.dispatchAsyncExecutesBlock = true
        profiler.observe(episode(.recovered, sampling: true, reporting: true))

        // -- Assert --
        XCTAssertEqual(fixture.inspector.captures, 1)
        XCTAssertEqual(fixture.results.count, 2)
        guard case .failure(.missingMainThread) = try XCTUnwrap(fixture.results.first) else {
            return XCTFail("The first hang ended before the queue could sample it")
        }
        XCTAssertEqual(try XCTUnwrap(fixture.results.last).get().nodes.map(\.sampleCount), [1])
    }

    func testObserve_whenRecoveryPrecedesPendingSample_shouldKeepOnlyEarlierSamples() throws {
        // -- Arrange --
        let fixture = Fixture()
        let profiler = fixture.makeProfiler()
        profiler.observe(episode(.ongoing, sampling: true, reporting: true))
        fixture.queue.dispatchAsyncExecutesBlock = false

        // -- Act --
        profiler.observe(episode(.recovered, sampling: true, reporting: true))
        fixture.queue.invokeLastDispatchAfterWorkItem()
        fixture.queue.invokeLastDispatchAsync()

        // -- Assert --
        XCTAssertEqual(fixture.inspector.captures, 1)
        XCTAssertEqual(try XCTUnwrap(fixture.results.first).get().nodes.map(\.sampleCount), [1])
    }

    func testObserve_whenRecoveryOccursDuringUnwind_shouldDiscardTheInFlightSample() throws {
        // -- Arrange --
        let fixture = Fixture()
        let profiler = fixture.makeProfiler()
        profiler.observe(episode(.ongoing, sampling: true, reporting: true))
        fixture.queue.dispatchAsyncExecutesBlock = false
        let recovery = episode(.recovered, sampling: true, reporting: true)
        fixture.inspector.onCapture = { [weak profiler] in profiler?.observe(recovery) }

        // -- Act --
        fixture.queue.invokeLastDispatchAfterWorkItem()
        fixture.queue.invokeLastDispatchAsync()

        // -- Assert --
        XCTAssertEqual(fixture.inspector.captures, 2)
        XCTAssertEqual(try XCTUnwrap(fixture.results.first).get().nodes.map(\.sampleCount), [1])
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

    func testObserve_whenWorkerNameChanges_shouldKeepOneTreeForItsStableID() throws {
        // -- Arrange --
        let fixture = Fixture()
        let worker = SentryThread(threadId: 42)
        worker.name = "old name"
        worker.stacktrace = fixture.mainThread.stacktrace
        fixture.inspector.allThreads = [fixture.mainThread, worker]
        let profiler = fixture.makeProfiler()
        profiler.observe(episode(.ongoing, sampling: true, reporting: true))

        // -- Act --
        worker.name = "new name"
        fixture.inspector.allThreads = [worker, fixture.mainThread]
        fixture.queue.invokeLastDispatchAfterWorkItem()
        profiler.observe(episode(.recovered, sampling: true, reporting: true))

        // -- Assert --
        let payload = try XCTUnwrap(fixture.results.first).get()
        XCTAssertEqual(payload.trees.map(\.threadAttributed), [true, false])
        XCTAssertEqual(payload.nodes.map(\.sampleCount), [2, 2])
    }

    func testObserve_whenNodeTableIsFull_shouldCountKnownStacksUntilANewPathFails() throws {
        // -- Arrange --
        let fixture = Fixture()
        let profiler = fixture.makeProfiler()
        // 10 snapshots of 20 threads with 100 new nodes each hit the limit exactly.
        let frame = Frame()
        frame.instructionAddress = "0x1000"
        fixture.inspector.allThreads = (0..<20).map { index in
            let thread = SentryThread(threadId: NSNumber(value: index))
            thread.isMain = NSNumber(value: index == 0)
            thread.stacktrace = SentryStacktrace(frames: Array(repeating: frame, count: 100), registers: [:])
            return thread
        }

        // -- Act --
        profiler.observe(episode(.ongoing, sampling: true, reporting: false))
        for index in 1..<10 {
            frame.instructionAddress = String(format: "0x%x", 0x1000 + index)
            fixture.queue.invokeLastDispatchAfterWorkItem()
        }
        // Repeat the last snapshot at capacity, then try a path that needs new nodes.
        fixture.queue.invokeLastDispatchAfterWorkItem()
        frame.instructionAddress = "0x2000"
        fixture.queue.invokeLastDispatchAfterWorkItem()
        profiler.observe(episode(.ongoing, sampling: true, reporting: true))
        XCTAssertTrue(fixture.results.isEmpty)
        profiler.observe(episode(.recovered, sampling: true, reporting: true))

        // -- Assert --
        XCTAssertEqual(fixture.queue.dispatchAfterWorkItemInvocations.count, 11)
        XCTAssertEqual(fixture.inspector.captures, 12)
        let payload = try XCTUnwrap(fixture.results.first).get()
        XCTAssertEqual(payload.nodes.count, 20_000)
        XCTAssertEqual(payload.frames.count, 10)
        XCTAssertEqual(payload.nodes.filter { $0.sampleCount == 2 }.count, 2_000)
    }

    func testObserve_whenNodeLimitCutsThroughStack_shouldNotReportAnIncompleteObservation() throws {
        // -- Arrange --
        let fixture = Fixture()
        let profiler = fixture.makeProfiler()
        let frame = Frame()
        frame.instructionAddress = "0x1000"
        fixture.inspector.allThreads = (0..<20).map { index in
            let thread = SentryThread(threadId: NSNumber(value: index))
            thread.isMain = NSNumber(value: index == 0)
            thread.stacktrace = SentryStacktrace(frames: Array(repeating: frame, count: 100), registers: [:])
            return thread
        }
        profiler.observe(episode(.ongoing, sampling: true, reporting: true))
        for index in 1..<9 {
            frame.instructionAddress = String(format: "0x%x", 0x1000 + index)
            fixture.queue.invokeLastDispatchAfterWorkItem()
        }
        frame.instructionAddress = "0x1009"
        let lastThread = try XCTUnwrap(fixture.inspector.allThreads?.last)
        lastThread.stacktrace = SentryStacktrace(frames: Array(repeating: frame, count: 99), registers: [:])
        fixture.queue.invokeLastDispatchAfterWorkItem()
        fixture.mainThread.stacktrace = SentryStacktrace(frames: [frame, frame], registers: [:])
        fixture.inspector.allThreads = [fixture.mainThread]
        frame.instructionAddress = "0x100a"

        // -- Act --
        fixture.queue.invokeLastDispatchAfterWorkItem()
        profiler.observe(episode(.recovered, sampling: true, reporting: true))

        // -- Assert --
        let payload = try XCTUnwrap(fixture.results.first).get()
        XCTAssertEqual(payload.nodes.count, 19_999)
        XCTAssertFalse(payload.frames.contains { $0.instructionAddress == "0x100a" })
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

    func testObserve_whenDiskIsAvailable_shouldPersistSamplesInMappedCollection() throws {
        // -- Arrange --
        let fixture = Fixture()
        let files = try makeFiles(fixture)
        defer { files.deleteAllFolders() }
        let store = SentryAppHangStore(fileManager: files, runId: SentryCurrentRun().id)
        let persistence = SentryAppHangProfiler.Persistence(store: store, queue: TestSentryDispatchQueueWrapper()) {
            .init(release: nil, environment: nil, dist: nil, scope: nil, crashHandlerEnabled: true)
        }
        let profiler = SentryAppHangProfiler(interval: 0.25, maxDuration: 10, dependencies: fixture, queue: fixture.queue, persistence: persistence) { [fixture] _, result in
            fixture.results.record(result)
        }
        let id = UUID()

        // -- Act --
        profiler.observe(.init(id: id, duration: .seconds(1), isSamplingEligible: true, isReportingEligible: true, outcome: .ongoing))
        fixture.date.setSystemUptime(0.25)
        fixture.queue.invokeLastDispatchAfterWorkItem()
        profiler.observe(.init(id: id, duration: .seconds(2), isSamplingEligible: true, isReportingEligible: true, outcome: .recovered))

        // -- Assert --
        let collections = SentryDefaultHangCollectionStore(fileManager: files)
        let capacities = SentryHangPersistence.Capacities(images: 20_000, frames: 20_000, nodes: 20_000, stringBytes: 4 * 1_024 * 1_024)
        let view = try SentryMmapHangPersistence.openReadView(id: .init(rawValue: id), maximumCapacities: capacities, store: collections)
        XCTAssertEqual(try view.node(at: 0).exclusiveSampleCount, 2)
        XCTAssertEqual(try XCTUnwrap(fixture.results.first).get().nodes.map(\.sampleCount), [2])
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.getSentryPathAsURL().appendingPathComponent("app-hang-v3.flamegraph").path))
    }

    func testObserve_whenMetadataWriterIsBusy_shouldKeepRecordingMappedSamples() throws {
        // -- Arrange --
        let fixture = Fixture()
        let files = try makeFiles(fixture)
        defer { files.deleteAllFolders() }
        let store = SentryAppHangStore(fileManager: files, runId: SentryCurrentRun().id)
        let writer = TestSentryDispatchQueueWrapper()
        writer.dispatchAsyncExecutesBlock = false
        let persistence = SentryAppHangProfiler.Persistence(store: store, queue: writer) {
            .init(release: nil, environment: nil, dist: nil, scope: nil, crashHandlerEnabled: true)
        }
        let profiler = SentryAppHangProfiler(interval: 0.25, maxDuration: 3, dependencies: fixture, queue: fixture.queue, persistence: persistence) { _, _ in
            XCTFail("Reaching the sampling deadline must not end observation")
        }
        let episode = episode(.ongoing, sampling: true, reporting: true)

        // -- Act --
        profiler.observe(episode)
        for second in 1...3 {
            fixture.date.advance(by: 1)
            fixture.date.setSystemUptime(TimeInterval(second))
            fixture.queue.invokeLastDispatchAfterWorkItem()
            profiler.observe(.init(id: episode.id, duration: .seconds(1 + second), isSamplingEligible: true, isReportingEligible: true, outcome: .ongoing))
        }
        profiler.stop()

        // -- Assert --
        XCTAssertEqual(fixture.inspector.captures, 3)
        let id = SentryHangPersistence.ID(rawValue: episode.id)
        XCTAssertNil(try store.readEpisode(id: id))
        let view = try store.readCollection(id: id)
        XCTAssertEqual(try view.node(at: 0).exclusiveSampleCount, 3)
        writer.dispatchAsyncInvocations.invocations.forEach { $0() }
        let record = try XCTUnwrap(store.readEpisode(id: id))
        XCTAssertEqual(record.state, .unresolved)
        XCTAssertEqual(record.duration, 4)
    }

    func testObserve_whenHangOutlastsSampling_shouldKeepUpdatingEpisodeTiming() throws {
        // -- Arrange --
        let fixture = Fixture()
        let files = try makeFiles(fixture)
        defer { files.deleteAllFolders() }
        let store = SentryAppHangStore(fileManager: files, runId: SentryCurrentRun().id)
        let persistence = SentryAppHangProfiler.Persistence(store: store, queue: TestSentryDispatchQueueWrapper()) {
            .init(release: nil, environment: nil, dist: nil, scope: nil, crashHandlerEnabled: true)
        }
        let profiler = SentryAppHangProfiler(interval: 0.25, maxDuration: 0.5, dependencies: fixture, queue: fixture.queue, persistence: persistence) { _, _ in }
        let id = UUID()
        profiler.observe(.init(id: id, duration: .seconds(1), isSamplingEligible: true, isReportingEligible: true, outcome: .ongoing))
        fixture.date.advance(by: 0.5)
        fixture.date.setSystemUptime(0.5)
        fixture.queue.invokeLastDispatchAfterWorkItem()

        // -- Act --
        fixture.date.advance(by: 5.5)
        fixture.date.setSystemUptime(6)
        profiler.observe(.init(id: id, duration: .seconds(7), isSamplingEligible: true, isReportingEligible: true, outcome: .ongoing))

        // -- Assert --
        let record = try XCTUnwrap(store.readEpisode(id: .init(rawValue: id)))
        XCTAssertEqual(record.duration, 7)
        XCTAssertNotNil(record.timing.profilingStartedAt)
        XCTAssertNotNil(record.timing.profilingEndedAt)
        XCTAssertEqual(fixture.inspector.captures, 1)
    }

    func testObserve_whenMappedCollectionCannotBeCreated_shouldRecoverFromMemory() throws {
        // -- Arrange --
        let fixture = Fixture()
        let files = try makeFiles(fixture)
        defer { files.deleteAllFolders() }
        let store = SentryAppHangStore(fileManager: files, runId: SentryCurrentRun().id)
        let persistence = SentryAppHangProfiler.Persistence(store: store, queue: TestSentryDispatchQueueWrapper()) {
            .init(release: nil, environment: nil, dist: nil, scope: nil, crashHandlerEnabled: true)
        }
        let profiler = SentryAppHangProfiler(interval: 0.25, maxDuration: 10, dependencies: fixture, queue: fixture.queue, persistence: persistence) { [fixture] _, result in
            fixture.results.record(result)
        }
        let episode = episode(.ongoing, sampling: true, reporting: true)
        let id = SentryHangPersistence.ID(rawValue: episode.id)
        let existingDirectory = try store.collections.createDirectory(for: id)

        // -- Act --
        profiler.observe(episode)
        XCTAssertNil(try store.readEpisode(id: id), "In-memory sampling must not leave restart evidence")
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.getSentryPathAsURL().appendingPathComponent("app-hang-v3.plist").path))
        fixture.date.setSystemUptime(0.25)
        fixture.queue.invokeLastDispatchAfterWorkItem()
        profiler.observe(.init(id: episode.id, duration: .seconds(2), isSamplingEligible: true, isReportingEligible: true, outcome: .recovered))

        // -- Assert --
        XCTAssertEqual(try XCTUnwrap(fixture.results.first).get().nodes.map(\.sampleCount), [2])
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: existingDirectory.path).isEmpty)
        XCTAssertThrowsError(try store.readCollection(id: id))
        let pending = try XCTUnwrap(store.pendingReports().first)
        XCTAssertEqual(pending.id, episode.id)
        XCTAssertNotNil(store.readDiagnostic(for: pending))
        let relaunched = SentryAppHangStore(fileManager: files, runId: SentryCurrentRun().id)
        XCTAssertTrue(relaunched.pendingReports().isEmpty)
        store.complete(pending)
        XCTAssertTrue(store.pendingReports().isEmpty)
    }

    func testObserve_whenInitialRecordWriteFails_shouldRetryWithOriginalStartTime() throws {
        // -- Arrange --
        let fixture = Fixture()
        let files = try makeFiles(fixture)
        defer { files.deleteAllFolders() }
        let store = SentryAppHangStore(fileManager: files, runId: SentryCurrentRun().id)
        let persistence = SentryAppHangProfiler.Persistence(store: store, queue: TestSentryDispatchQueueWrapper()) {
            .init(release: nil, environment: nil, dist: nil, scope: nil, crashHandlerEnabled: true)
        }
        let profiler = SentryAppHangProfiler(interval: 0.25, maxDuration: 10, dependencies: fixture, queue: fixture.queue, persistence: persistence) { _, _ in }
        let id = SentryHangPersistence.ID(rawValue: UUID())
        let start = fixture.date.date().addingTimeInterval(-0.25)
        profiler.observe(.init(id: id.rawValue, duration: .milliseconds(250), isSamplingEligible: true, isReportingEligible: false, outcome: .ongoing))
        let directory = try XCTUnwrap(store.collections.existingDirectory(for: id))
        let contextPath = directory.appendingPathComponent("context.plist").path
        try SentryFileManager.createDirectory(atPath: contextPath)
        fixture.date.advance(by: 0.75)
        profiler.observe(.init(id: id.rawValue, duration: .seconds(1), isSamplingEligible: true, isReportingEligible: true, outcome: .ongoing))
        XCTAssertNil(try store.readEpisode(id: id))

        // -- Act --
        files.removeFile(atPath: contextPath)
        fixture.date.advance(by: 1)
        profiler.observe(.init(id: id.rawValue, duration: .seconds(2), isSamplingEligible: true, isReportingEligible: true, outcome: .ongoing))

        // -- Assert --
        let record = try XCTUnwrap(store.readEpisode(id: id))
        XCTAssertEqual(record.startedAt, start)
        XCTAssertEqual(record.duration, 2)
    }

    func testObserve_whenReportable_shouldPersistUnresolvedAndRecordRecoveryBeforeHandoff() throws {
        // -- Arrange --
        let fixture = Fixture()
        let files = try makeFiles(fixture)
        defer { files.deleteAllFolders() }
        let store = SentryAppHangStore(fileManager: files, runId: SentryCurrentRun().id)
        let writer = TestSentryDispatchQueueWrapper()
        let persistence = SentryAppHangProfiler.Persistence(store: store, queue: writer) {
            .init(release: "example@1", environment: nil, dist: nil, scope: nil, crashHandlerEnabled: true)
        }
        let onHandoff = Invocations<SentryAppHangRecord.State>()
        let profiler = SentryAppHangProfiler(interval: 0.25, maxDuration: 10, dependencies: fixture, queue: fixture.queue, persistence: persistence) { _, _ in
            do {
                let record = try XCTUnwrap(store.pendingReports().first)
                XCTAssertNotNil(store.readDiagnostic(for: record))
                onHandoff.record(record.state)
            } catch {
                XCTFail("Expected a persisted episode before handoff: \(error)")
            }
        }
        let id = UUID()

        // -- Act and assert --
        profiler.observe(.init(id: id, duration: .milliseconds(250), isSamplingEligible: true, isReportingEligible: false, outcome: .ongoing))
        XCTAssertNil(try store.readEpisode(id: .init(rawValue: id)))
        profiler.observe(.init(id: id, duration: .seconds(1), isSamplingEligible: true, isReportingEligible: true, outcome: .ongoing))
        let unresolved = try XCTUnwrap(store.readEpisode(id: .init(rawValue: id)))
        XCTAssertEqual(unresolved.state, .unresolved)

        writer.dispatchAsyncExecutesBlock = false
        let initialWrites = writer.dispatchAsyncCalled
        fixture.date.setSystemUptime(1)
        fixture.queue.invokeLastDispatchAfterWorkItem()
        fixture.date.setSystemUptime(1.25)
        fixture.queue.invokeLastDispatchAfterWorkItem()
        profiler.observe(.init(id: id, duration: .seconds(2), isSamplingEligible: true, isReportingEligible: true, outcome: .recovered))

        XCTAssertTrue(onHandoff.isEmpty)
        let view = try store.readCollection(id: .init(rawValue: id))
        XCTAssertEqual(try view.node(at: 0).exclusiveSampleCount, 3)
        writer.dispatchAsyncInvocations.invocations.dropFirst(initialWrites).forEach { $0() }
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

    private func makeFiles(_ fixture: Fixture) throws -> SentryFileManager {
        let options = Options()
        options.dsn = "https://test@example.invalid/1"
        options.cacheDirectoryPath = NSTemporaryDirectory().appending(UUID().uuidString)
        return try SentryFileManager(options: options, dateProvider: fixture.date, dispatchQueueWrapper: fixture.queue)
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
