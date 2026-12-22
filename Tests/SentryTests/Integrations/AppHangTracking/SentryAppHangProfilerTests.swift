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
        profiler.observe(fixture.episode(.ongoing, sampling: false, reporting: false))
        XCTAssertEqual(fixture.inspector.captures, 0)
        profiler.observe(fixture.episode(.ongoing, reporting: false))
        XCTAssertEqual(fixture.inspector.captures, 1)
        XCTAssertEqual(try XCTUnwrap(fixture.queue.dispatchAfterWorkItemInvocations.last).interval, 0.25)
        fixture.date.setSystemUptime(20.25)
        fixture.queue.invokeLastDispatchAfterWorkItem()
        XCTAssertEqual(fixture.inspector.captures, 2)
        fixture.date.setSystemUptime(20.5)
        fixture.queue.invokeLastDispatchAfterWorkItem()
        XCTAssertEqual(fixture.inspector.captures, 2)

        profiler.observe(fixture.episode(.ongoing))
        XCTAssertEqual(fixture.inspector.captures, 2)
        profiler.observe(fixture.episode(.recovered))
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
        profiler.observe(fixture.episode(.ongoing, reporting: false))

        // -- Assert --
        let scheduledSample = try XCTUnwrap(fixture.queue.dispatchAfterWorkItemInvocations.last)
        XCTAssertEqual(scheduledSample.interval, 0.125)
    }

    func testObserve_whenHangRecoversBelowReportingThreshold_shouldDiscardSamples() {
        // -- Arrange --
        let fixture = Fixture()
        let profiler = fixture.makeProfiler()
        profiler.observe(fixture.episode(.ongoing, reporting: false))

        // -- Act --
        profiler.observe(fixture.episode(.recovered, reporting: false))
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
        profiler.observe(fixture.episode(.ongoing))
        profiler.observe(fixture.episode(.recovered))
        profiler.observe(fixture.episode(.ongoing))

        // -- Act --
        fixture.queue.dispatchAsyncInvocations.invocations.forEach { $0() }
        fixture.queue.dispatchAsyncExecutesBlock = true
        profiler.observe(fixture.episode(.recovered))

        // -- Assert --
        XCTAssertEqual(fixture.inspector.captures, 1)
        XCTAssertEqual(fixture.results.count, 2)
        guard case .failure(.missingMainThread) = try XCTUnwrap(fixture.results.first) else {
            return XCTFail("The first hang ended before the queue could sample it")
        }
        XCTAssertEqual(try XCTUnwrap(fixture.results.last).get().nodes.map(\.sampleCount), [1])
    }

    func testObserve_whenNextHangStartsBeforePreviousFinalization_shouldKeepRecordingsSeparate() throws {
        // -- Arrange --
        let fixture = Fixture()
        let profiler = fixture.makeProfiler()
        let first = fixture.episode(.ongoing)
        let second = fixture.episode(.ongoing)
        profiler.observe(first)
        fixture.queue.dispatchAsyncInvocations.removeAll()
        fixture.queue.dispatchAsyncExecutesBlock = false
        let nextFrame = Frame()
        nextFrame.instructionAddress = "0x2000"
        fixture.mainThread.stacktrace = SentryStacktrace(frames: [nextFrame], registers: [:])

        // -- Act --
        profiler.observe(fixture.episode(.recovered, id: first.id))
        profiler.observe(second)
        fixture.queue.dispatchAsyncInvocations.invocations.forEach { $0() }
        fixture.queue.dispatchAsyncExecutesBlock = true
        profiler.observe(fixture.episode(.recovered, id: second.id))

        // -- Assert --
        let payloads = try fixture.results.invocations.map { try $0.get() }
        XCTAssertEqual(payloads.map { $0.frames.map(\.instructionAddress) }, [["0x1000"], ["0x2000"]])
        XCTAssertEqual(payloads.map { $0.nodes.map(\.sampleCount) }, [[1], [1]])
    }

    func testObserve_whenRecoveryPrecedesPendingSample_shouldKeepOnlyEarlierSamples() throws {
        // -- Arrange --
        let fixture = Fixture()
        let profiler = fixture.makeProfiler()
        profiler.observe(fixture.episode(.ongoing))
        fixture.queue.dispatchAsyncExecutesBlock = false

        // -- Act --
        profiler.observe(fixture.episode(.recovered))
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
        profiler.observe(fixture.episode(.ongoing))
        fixture.queue.dispatchAsyncExecutesBlock = false
        let recovery = fixture.episode(.recovered)
        fixture.inspector.onCapture = { [weak profiler] in profiler?.observe(recovery) }

        // -- Act --
        fixture.queue.invokeLastDispatchAfterWorkItem()
        fixture.queue.invokeLastDispatchAsync()

        // -- Assert --
        XCTAssertEqual(fixture.inspector.captures, 2)
        XCTAssertEqual(try XCTUnwrap(fixture.results.first).get().nodes.map(\.sampleCount), [1])
    }

    func testStop_whenUnwinding_shouldPreserveOnlyEarlierSamplesForInterruption() throws {
        // -- Arrange --
        let fixture = Fixture()
        let profiler = fixture.makeProfiler()
        let hang = fixture.episode(.ongoing)
        profiler.observe(hang)
        fixture.inspector.onCapture = { [weak profiler] in profiler?.stop() }

        // -- Act --
        fixture.queue.invokeLastDispatchAfterWorkItem()
        profiler.observe(fixture.episode(.interrupted, id: hang.id))

        // -- Assert --
        XCTAssertEqual(fixture.inspector.captures, 2)
        XCTAssertEqual(fixture.queue.dispatchAfterWorkItemInvocations.count, 1)
        let payload = try XCTUnwrap(fixture.results.first).get()
        XCTAssertEqual(payload.nodes.map(\.sampleCount), [1])
    }

    func testObserve_whenWorkersShareNamesAndChangeOrder_shouldKeepSeparateTreesByID() throws {
        // -- Arrange --
        let fixture = Fixture()
        let firstWorker = SentryThread(threadId: 42)
        let secondWorker = SentryThread(threadId: 43)
        firstWorker.name = "worker"
        secondWorker.name = "worker"
        let firstFrame = Frame()
        firstFrame.instructionAddress = "0x2000"
        let secondFrame = Frame()
        secondFrame.instructionAddress = "0x3000"
        firstWorker.stacktrace = SentryStacktrace(frames: [firstFrame], registers: [:])
        secondWorker.stacktrace = SentryStacktrace(frames: [secondFrame], registers: [:])
        fixture.inspector.allThreads = [fixture.mainThread, firstWorker, secondWorker]
        let profiler = fixture.makeProfiler()
        let hang = fixture.episode(.ongoing)
        profiler.observe(hang)

        // -- Act --
        firstWorker.name = "renamed worker"
        fixture.inspector.allThreads = [secondWorker, fixture.mainThread, firstWorker]
        fixture.queue.invokeLastDispatchAfterWorkItem()
        profiler.observe(fixture.episode(.recovered, id: hang.id))

        // -- Assert --
        let payload = try XCTUnwrap(fixture.results.first).get()
        let workerTrees = payload.trees.filter { $0.threadAttributed == false }
        XCTAssertEqual(workerTrees.count, 2)
        let workerAddresses = try workerTrees.map { tree in
            XCTAssertEqual(tree.roots.count, 1)
            let root = try XCTUnwrap(tree.roots.first)
            let node = try XCTUnwrap(payload.nodes.element(at: root.value))
            XCTAssertEqual(node.sampleCount, 2)
            return try XCTUnwrap(payload.frames.element(at: node.frameID.value)).instructionAddress
        }
        XCTAssertEqual(workerAddresses.sorted(), ["0x2000", "0x3000"])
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
        profiler.observe(fixture.episode(.ongoing, reporting: false))
        for index in 1..<10 {
            frame.instructionAddress = String(format: "0x%x", 0x1000 + index)
            fixture.queue.invokeLastDispatchAfterWorkItem()
        }
        // Repeat the last snapshot at capacity, then try a path that needs new nodes.
        fixture.queue.invokeLastDispatchAfterWorkItem()
        frame.instructionAddress = "0x2000"
        fixture.queue.invokeLastDispatchAfterWorkItem()
        profiler.observe(fixture.episode(.ongoing))
        XCTAssertTrue(fixture.results.isEmpty)
        profiler.observe(fixture.episode(.recovered))

        // -- Assert --
        XCTAssertEqual(fixture.queue.dispatchAfterWorkItemInvocations.count, 11)
        XCTAssertEqual(fixture.inspector.captures, 12)
        let payload = try XCTUnwrap(fixture.results.first).get()
        XCTAssertEqual(payload.nodes.count, 20_000)
        XCTAssertEqual(payload.frames.count, 10)
        XCTAssertEqual(payload.nodes.filter { $0.sampleCount == 2 }.count, 2_000)
    }

    func testObserve_whenSnapshotFails_shouldRetryAtNextInterval() throws {
        // -- Arrange --
        let fixture = Fixture()
        let profiler = fixture.makeProfiler()
        fixture.inspector.allThreads = []
        profiler.observe(fixture.episode(.ongoing, reporting: false))

        // -- Act --
        fixture.inspector.allThreads = [fixture.mainThread]
        fixture.date.setSystemUptime(0.25)
        fixture.queue.invokeLastDispatchAfterWorkItem()
        profiler.observe(fixture.episode(.recovered))

        // -- Assert --
        XCTAssertEqual(fixture.inspector.captures, 2)
        let payload = try XCTUnwrap(fixture.results.first).get()
        XCTAssertEqual(payload.nodes.map(\.sampleCount), [1])
    }

    func testObserve_whenFirstUnwindIsInFlight_shouldPublishEligibilityAndRecoveryWithoutWaiting() throws {
        // -- Arrange --
        let fixture = Fixture()
        let files = try makeFiles(fixture)
        defer { files.deleteAllFolders() }
        let store = SentryAppHangStore(fileManager: files, runId: SentryCurrentRun().id, reportQueue: TestSentryDispatchQueueWrapper())
        let profiler = fixture.makeProfiler(store: store, maxDuration: 10) { _, _ in }
        let hang = fixture.episode(.ongoing)
        let id = SentryHangPersistence.ID(rawValue: hang.id)
        let recovery = fixture.episode(.recovered, id: hang.id)
        let states = Invocations<SentryAppHangRecord.State>()
        fixture.inspector.onCapture = { [weak profiler, queue = fixture.queue] in
            queue.dispatchAsyncExecutesBlock = false
            do {
                states.record(try XCTUnwrap(store.readEpisode(id: id)).state)
                profiler?.observe(recovery)
                states.record(try XCTUnwrap(store.readEpisode(id: id)).state)
            } catch {
                XCTFail("Expected readable evidence during the unwind: \(error)")
            }
        }

        // -- Act --
        profiler.observe(hang)
        fixture.queue.invokeLastDispatchAsync()

        // -- Assert --
        XCTAssertEqual(states.invocations, [.unresolved, .recovered])
    }

    func testObserve_whenDiskIsAvailable_shouldPersistSamplesInMappedCollection() throws {
        // -- Arrange --
        let fixture = Fixture()
        let files = try makeFiles(fixture)
        defer { files.deleteAllFolders() }
        let store = SentryAppHangStore(fileManager: files, runId: SentryCurrentRun().id, reportQueue: TestSentryDispatchQueueWrapper())
        let profiler = fixture.makeProfiler(store: store, maxDuration: 10) { [fixture] _, result in
            fixture.results.record(result)
        }
        let id = UUID()

        // -- Act --
        profiler.observe(fixture.episode(.ongoing, id: id))
        fixture.date.setSystemUptime(0.25)
        fixture.queue.invokeLastDispatchAfterWorkItem()
        profiler.observe(fixture.episode(.recovered, id: id, duration: .seconds(2)))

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
        let writer = TestSentryDispatchQueueWrapper()
        writer.dispatchAsyncExecutesBlock = false
        let store = SentryAppHangStore(fileManager: files, runId: SentryCurrentRun().id, reportQueue: writer)
        let profiler = fixture.makeProfiler(store: store, maxDuration: 3) { _, _ in
            XCTFail("Reaching the sampling deadline must not end observation")
        }
        let episode = fixture.episode(.ongoing)

        // -- Act --
        profiler.observe(episode)
        for second in 1...3 {
            fixture.date.advance(by: 1)
            fixture.date.setSystemUptime(TimeInterval(second))
            fixture.queue.invokeLastDispatchAfterWorkItem()
            profiler.observe(fixture.episode(.ongoing, id: episode.id, duration: .seconds(1 + second)))
        }
        profiler.stop()

        // -- Assert --
        XCTAssertEqual(fixture.inspector.captures, 3)
        let id = SentryHangPersistence.ID(rawValue: episode.id)
        XCTAssertEqual(try store.readEpisode(id: id)?.duration, 4)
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
        let store = SentryAppHangStore(fileManager: files, runId: SentryCurrentRun().id, reportQueue: TestSentryDispatchQueueWrapper())
        let profiler = fixture.makeProfiler(store: store, maxDuration: 0.5) { _, _ in }
        let id = UUID()
        profiler.observe(fixture.episode(.ongoing, id: id))
        fixture.date.advance(by: 0.5)
        fixture.date.setSystemUptime(0.5)
        fixture.queue.invokeLastDispatchAfterWorkItem()

        // -- Act --
        fixture.date.advance(by: 5.5)
        fixture.date.setSystemUptime(6)
        profiler.observe(fixture.episode(.ongoing, id: id, duration: .seconds(7)))

        // -- Assert --
        let record = try XCTUnwrap(store.readEpisode(id: .init(rawValue: id)))
        XCTAssertEqual(record.duration, 7)
        XCTAssertNotNil(record.timing.profilingStartedAt)
        XCTAssertNotNil(record.timing.profilingEndedAt)
        XCTAssertEqual(fixture.inspector.captures, 1)
    }

    func testObserve_whenNextHangRecoversBeforeSampling_shouldNotReusePreviousProfilingTimes() throws {
        // -- Arrange --
        let fixture = Fixture()
        let files = try makeFiles(fixture)
        defer { files.deleteAllFolders() }
        let store = SentryAppHangStore(fileManager: files, runId: SentryCurrentRun().id, reportQueue: TestSentryDispatchQueueWrapper())
        let profiler = fixture.makeProfiler(store: store)
        let first = fixture.episode(.ongoing)
        profiler.observe(first)
        profiler.observe(fixture.episode(.recovered, id: first.id))
        let firstRecord = try XCTUnwrap(store.readEpisode(id: .init(rawValue: first.id)))
        XCTAssertNotNil(firstRecord.timing.profilingStartedAt)
        XCTAssertNotNil(firstRecord.timing.profilingEndedAt)
        fixture.date.advance(by: 10)
        fixture.queue.dispatchAsyncExecutesBlock = false
        let second = fixture.episode(.ongoing)

        // -- Act --
        profiler.observe(second)
        profiler.observe(fixture.episode(.recovered, id: second.id))

        // -- Assert --
        let secondRecord = try XCTUnwrap(store.readEpisode(id: .init(rawValue: second.id)))
        XCTAssertEqual(secondRecord.state, .recovered)
        XCTAssertNil(secondRecord.timing.profilingStartedAt)
        XCTAssertNil(secondRecord.timing.profilingEndedAt)
    }

    func testObserve_whenMappedCollectionCannotBeCreated_shouldRecoverFromMemory() throws {
        // -- Arrange --
        let fixture = Fixture()
        let files = try makeFiles(fixture)
        defer { files.deleteAllFolders() }
        let store = SentryAppHangStore(fileManager: files, runId: SentryCurrentRun().id, reportQueue: TestSentryDispatchQueueWrapper())
        let profiler = fixture.makeProfiler(store: store, maxDuration: 10) { [fixture] _, result in
            fixture.results.record(result)
        }
        let episode = fixture.episode(.ongoing)
        let id = SentryHangPersistence.ID(rawValue: episode.id)
        let existingDirectory = try store.collections.createDirectory(for: id)

        // -- Act --
        profiler.observe(episode)
        XCTAssertNil(try store.readEpisode(id: id), "In-memory sampling must not leave restart evidence")
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.getSentryPathAsURL().appendingPathComponent("app-hang-v3.plist").path))
        fixture.date.setSystemUptime(0.25)
        fixture.queue.invokeLastDispatchAfterWorkItem()
        profiler.observe(fixture.episode(.recovered, id: episode.id, duration: .seconds(2)))

        // -- Assert --
        XCTAssertEqual(try XCTUnwrap(fixture.results.first).get().nodes.map(\.sampleCount), [2])
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: existingDirectory.path).isEmpty)
        XCTAssertThrowsError(try store.readCollection(id: id))
        let pending = try XCTUnwrap(store.pendingReports().first)
        XCTAssertEqual(pending.record.id, episode.id)
        let graph = try XCTUnwrap(store.readDiagnostic(for: pending))
        XCTAssertEqual(graph.nodes.map(\.sampleCount), [2])
        let relaunched = SentryAppHangStore(fileManager: files, runId: SentryCurrentRun().id, reportQueue: TestSentryDispatchQueueWrapper())
        XCTAssertTrue(relaunched.pendingReports().isEmpty)
        store.complete(pending)
        XCTAssertTrue(store.pendingReports().isEmpty)
    }

    func testObserve_whenContextWriteFails_shouldPublishEvidenceAndRetryOriginalContext() throws {
        // -- Arrange --
        let fixture = Fixture()
        let files = try makeFiles(fixture)
        defer { files.deleteAllFolders() }
        let store = SentryAppHangStore(fileManager: files, runId: SentryCurrentRun().id, reportQueue: TestSentryDispatchQueueWrapper())
        let profiler = fixture.makeProfiler(store: store, maxDuration: 10) { _, _ in }
        let id = SentryHangPersistence.ID(rawValue: UUID())
        let start = fixture.date.date().addingTimeInterval(-0.25)
        profiler.observe(fixture.episode(.ongoing, id: id.rawValue, duration: .milliseconds(250), reporting: false))
        let directory = try XCTUnwrap(store.collections.existingDirectory(for: id))
        let contextPath = directory.appendingPathComponent("context.plist").path
        try SentryFileManager.createDirectory(atPath: contextPath)
        fixture.date.advance(by: 0.75)
        profiler.observe(fixture.episode(.ongoing, id: id.rawValue, duration: .seconds(1)))
        XCTAssertEqual(try store.readEpisode(id: id)?.duration, 1)

        // -- Act --
        files.removeFile(atPath: contextPath)
        fixture.date.advance(by: 1)
        profiler.observe(fixture.episode(.ongoing, id: id.rawValue, duration: .seconds(2)))

        // -- Assert --
        XCTAssertFalse(try files.readData(fromPath: contextPath).isEmpty)
        let record = try XCTUnwrap(store.readEpisode(id: id))
        XCTAssertEqual(record.startedAt, start)
        XCTAssertEqual(record.duration, 2)
    }

    func testObserve_whenReportable_shouldPersistUnresolvedAndRecordRecoveryBeforeHandoff() throws {
        // -- Arrange --
        let fixture = Fixture()
        let files = try makeFiles(fixture)
        defer { files.deleteAllFolders() }
        let writer = TestSentryDispatchQueueWrapper()
        let store = SentryAppHangStore(fileManager: files, runId: SentryCurrentRun().id, reportQueue: writer)
        let onHandoff = Invocations<SentryAppHangRecord.State>()
        let profiler = fixture.makeProfiler(store: store, maxDuration: 10) { _, _ in
            do {
                let report = try XCTUnwrap(store.pendingReports().first)
                XCTAssertNotNil(store.readDiagnostic(for: report))
                onHandoff.record(report.record.state)
            } catch {
                XCTFail("Expected a persisted episode before handoff: \(error)")
            }
        }
        let id = UUID()

        // -- Act and assert --
        profiler.observe(fixture.episode(.ongoing, id: id, duration: .milliseconds(250), reporting: false))
        XCTAssertNil(try store.readEpisode(id: .init(rawValue: id)))
        profiler.observe(fixture.episode(.ongoing, id: id))
        let unresolved = try XCTUnwrap(store.readEpisode(id: .init(rawValue: id)))
        XCTAssertEqual(unresolved.state, .unresolved)

        writer.dispatchAsyncExecutesBlock = false
        let initialWrites = writer.dispatchAsyncCalled
        fixture.date.setSystemUptime(1)
        fixture.queue.invokeLastDispatchAfterWorkItem()
        fixture.date.setSystemUptime(1.25)
        fixture.queue.invokeLastDispatchAfterWorkItem()
        profiler.observe(fixture.episode(.recovered, id: id, duration: .seconds(2)))

        XCTAssertTrue(onHandoff.isEmpty)
        let view = try store.readCollection(id: .init(rawValue: id))
        XCTAssertEqual(try view.node(at: 0).exclusiveSampleCount, 3)
        writer.dispatchAsyncInvocations.invocations.dropFirst(initialWrites).forEach { $0() }
        XCTAssertEqual(onHandoff.first, .recovered)
    }

    func testRemoveObserver_whenCallbackIsInFlight_shouldStopSamplingBeforeDeliveringInterruption() throws {
        // -- Arrange --
        let fixture = Fixture()
        let profiler = fixture.makeProfiler()
        let delayTracker = TestRunLoopDelayTracker()
        let tracker = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker, dateProvider: fixture.date)
        let callbackStarted = expectation(description: "Ongoing callback started")
        let pollingFinished = expectation(description: "Polling callback returned")
        let resumeCallback = DispatchSemaphore(value: 0)
        let outcomes = Invocations<SentryAppHangEpisode.Outcome>()
        let token = tracker.addObserver(profilingThreshold: .milliseconds(250), reportingThreshold: .seconds(1), profiler: profiler) { episode in
            if episode.outcome == .ongoing {
                callbackStarted.fulfill()
                _ = resumeCallback.wait(timeout: .now() + 5)
            }
            outcomes.record(episode.outcome)
        }
        let handler = try XCTUnwrap(delayTracker.handler)
        DispatchQueue.global().async {
            handler(.init(duration: 1, isOngoing: true, observedAt: TestCurrentDateProvider.defaultStartingDate))
            pollingFinished.fulfill()
        }
        wait(for: [callbackStarted], timeout: 2)

        // -- Act --
        tracker.removeObserver(token: token)
        fixture.queue.invokeLastDispatchAfterWorkItem()
        resumeCallback.signal()
        wait(for: [pollingFinished], timeout: 2)

        // -- Assert --
        XCTAssertEqual(outcomes.invocations, [.ongoing, .interrupted])
        XCTAssertEqual(fixture.inspector.captures, 1)
        XCTAssertEqual(try XCTUnwrap(fixture.results.first).get().nodes.map(\.sampleCount), [1])
    }

    func testObserve_whenEverySnapshotFails_shouldExposeMissingDiagnostic() throws {
        // -- Arrange --
        let fixture = Fixture()
        let profiler = fixture.makeProfiler()
        fixture.inspector.allThreads = []
        profiler.observe(fixture.episode(.ongoing))

        // -- Act --
        profiler.observe(fixture.episode(.recovered))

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

        func episode(_ outcome: SentryAppHangEpisode.Outcome, id: UUID = UUID(), duration: SentryDuration = .seconds(1),
                     sampling: Bool = true, reporting: Bool = true) -> SentryAppHangEpisode {
            let observedAt = date.date()
            return SentryAppHangEpisode(
                id: id, startedAt: observedAt.addingTimeInterval(-duration.timeInterval), observedAt: observedAt,
                foregroundObservationEndedAt: outcome == .ongoing ? nil : observedAt, backgroundedAt: nil,
                duration: duration, isSamplingEligible: sampling, isReportingEligible: reporting, outcome: outcome
            )
        }

        func makeProfiler(store: SentryAppHangStore? = nil, maxDuration: TimeInterval = 0.5,
                          onFinished: SentryAppHangProfiler.Completion? = nil) -> SentryAppHangProfiler {
            SentryAppHangProfiler(interval: 0.25, maxDuration: maxDuration, dependencies: self,
                                  queue: queue, episodeQueue: TestSentryDispatchQueueWrapper(), store: store, crashHandlerEnabled: true, context: {
                .init(release: "example@1", environment: nil, dist: nil, scope: nil, inAppIncludes: nil)
            }, onFinished: onFinished ?? { [results] _, result in
                results.record(result)
            })
        }
    }

    private final class TestRunLoopDelayTracker: SentryRunLoopDelayTracker {
        var handler: SentryRunLoopDelayTrackerHandler?

        func addObserver(handler: @escaping SentryRunLoopDelayTrackerHandler) -> SentryRunLoopDelayTrackerObserverToken {
            self.handler = handler
            return UUID()
        }

        func removeObserver(token: SentryRunLoopDelayTrackerObserverToken) {
            handler = nil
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
