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
        let fixture = try Fixture()
        let profiler = try fixture.makeProfiler()
        fixture.date.setSystemUptime(20)

        // -- Act and assert --
        profiler.observe(fixture.episode(.ongoing, sampling: false, reporting: false), onFinished: fixture.onFinished)
        XCTAssertEqual(fixture.inspector.captures, 0)
        profiler.observe(fixture.episode(.ongoing, reporting: false), onFinished: fixture.onFinished)
        XCTAssertEqual(fixture.inspector.captures, 1)
        XCTAssertEqual(try XCTUnwrap(fixture.queue.dispatchAfterWorkItemInvocations.last).interval, 0.25)
        fixture.date.setSystemUptime(20.25)
        fixture.queue.invokeLastDispatchAfterWorkItem()
        XCTAssertEqual(fixture.inspector.captures, 2)
        fixture.date.setSystemUptime(20.5)
        fixture.queue.invokeLastDispatchAfterWorkItem()
        XCTAssertEqual(fixture.inspector.captures, 2)

        profiler.observe(fixture.episode(.ongoing), onFinished: fixture.onFinished)
        XCTAssertEqual(fixture.inspector.captures, 2)
        profiler.observe(fixture.episode(.recovered), onFinished: fixture.onFinished)
        let payload = try XCTUnwrap(fixture.results.first).get()
        XCTAssertEqual(payload.nodes.first?.sampleCount, 2)
        XCTAssertEqual(logOutput.loggedMessages.filter { $0.contains("sampling reached its duration limit") }.count, 1)
    }

    func testObserve_whenCaptureTakesTime_shouldScheduleFromPreviousSampleStart() throws {
        // -- Arrange --
        let fixture = try Fixture()
        let profiler = try fixture.makeProfiler()
        fixture.date.setSystemUptime(20)
        fixture.inspector.onCapture = { [date = fixture.date] in date.setSystemUptime(20.125) }

        // -- Act --
        profiler.observe(fixture.episode(.ongoing, reporting: false), onFinished: fixture.onFinished)

        // -- Assert --
        let scheduledSample = try XCTUnwrap(fixture.queue.dispatchAfterWorkItemInvocations.last)
        XCTAssertEqual(scheduledSample.interval, 0.125)
    }

    func testObserve_whenHangRecoversBelowReportingThreshold_shouldDiscardSamples() throws {
        // -- Arrange --
        let fixture = try Fixture()
        let profiler = try fixture.makeProfiler()
        profiler.observe(fixture.episode(.ongoing, reporting: false), onFinished: fixture.onFinished)

        // -- Act --
        profiler.observe(fixture.episode(.recovered, reporting: false), onFinished: fixture.onFinished)
        fixture.queue.invokeLastDispatchAfterWorkItem()

        // -- Assert --
        XCTAssertEqual(fixture.inspector.captures, 1)
        XCTAssertTrue(fixture.results.isEmpty)
    }

    func testObserve_whenRecoveryPrecedesQueuedCapture_shouldSampleOnlyTheNextHang() throws {
        // -- Arrange --
        let fixture = try Fixture()
        let profiler = try fixture.makeProfiler()
        fixture.queue.dispatchAsyncExecutesBlock = false
        profiler.observe(fixture.episode(.ongoing), onFinished: fixture.onFinished)
        profiler.observe(fixture.episode(.recovered), onFinished: fixture.onFinished)
        let secondID = UUID()
        profiler.observe(fixture.episode(.ongoing, id: secondID), onFinished: fixture.onFinished)

        // -- Act --
        fixture.queue.dispatchAsyncInvocations.invocations.forEach { $0() }
        fixture.queue.dispatchAsyncExecutesBlock = true
        profiler.observe(fixture.episode(.recovered, id: secondID), onFinished: fixture.onFinished)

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
        let fixture = try Fixture()
        let profiler = try fixture.makeProfiler()
        let first = fixture.episode(.ongoing)
        let second = fixture.episode(.ongoing, id: UUID())
        profiler.observe(first, onFinished: fixture.onFinished)
        fixture.queue.dispatchAsyncInvocations.removeAll()
        fixture.queue.dispatchAsyncExecutesBlock = false
        let nextFrame = Frame()
        nextFrame.instructionAddress = "0x2000"
        fixture.mainThread.stacktrace = SentryStacktrace(frames: [nextFrame], registers: [:])

        // -- Act --
        profiler.observe(fixture.episode(.recovered, id: first.episode.id), onFinished: fixture.onFinished)
        profiler.observe(second, onFinished: fixture.onFinished)
        fixture.queue.dispatchAsyncInvocations.invocations.forEach { $0() }
        fixture.queue.dispatchAsyncExecutesBlock = true
        profiler.observe(fixture.episode(.recovered, id: second.episode.id), onFinished: fixture.onFinished)

        // -- Assert --
        let payloads = try fixture.results.invocations.map { try $0.get() }
        XCTAssertEqual(payloads.map { $0.frames.map(\.instructionAddress) }, [["0x1000"], ["0x2000"]])
        XCTAssertEqual(payloads.map { $0.nodes.map(\.sampleCount) }, [[1], [1]])
    }

    func testObserve_whenRecoveryPrecedesPendingSample_shouldKeepOnlyEarlierSamples() throws {
        // -- Arrange --
        let fixture = try Fixture()
        let profiler = try fixture.makeProfiler()
        profiler.observe(fixture.episode(.ongoing), onFinished: fixture.onFinished)
        fixture.queue.dispatchAsyncExecutesBlock = false

        // -- Act --
        profiler.observe(fixture.episode(.recovered), onFinished: fixture.onFinished)
        fixture.queue.invokeLastDispatchAfterWorkItem()
        fixture.queue.invokeLastDispatchAsync()

        // -- Assert --
        XCTAssertEqual(fixture.inspector.captures, 1)
        XCTAssertEqual(try XCTUnwrap(fixture.results.first).get().nodes.map(\.sampleCount), [1])
    }

    func testObserve_whenRecoveryOccursDuringUnwind_shouldDiscardTheInFlightSample() throws {
        // -- Arrange --
        let fixture = try Fixture()
        let profiler = try fixture.makeProfiler()
        profiler.observe(fixture.episode(.ongoing), onFinished: fixture.onFinished)
        fixture.queue.dispatchAsyncExecutesBlock = false
        let recovery = fixture.episode(.recovered)
        fixture.inspector.onCapture = { [weak profiler, onFinished = fixture.onFinished] in profiler?.observe(recovery, onFinished: onFinished) }

        // -- Act --
        fixture.queue.invokeLastDispatchAfterWorkItem()
        fixture.queue.invokeLastDispatchAsync()

        // -- Assert --
        XCTAssertEqual(fixture.inspector.captures, 2)
        XCTAssertEqual(try XCTUnwrap(fixture.results.first).get().nodes.map(\.sampleCount), [1])
    }

    func testStop_whenUnwinding_shouldPreserveOnlyEarlierSamplesForInterruption() throws {
        // -- Arrange --
        let fixture = try Fixture()
        let profiler = try fixture.makeProfiler()
        let hang = fixture.episode(.ongoing)
        profiler.observe(hang, onFinished: fixture.onFinished)
        fixture.inspector.onCapture = { [weak profiler] in profiler?.stopSampling() }

        // -- Act --
        fixture.queue.invokeLastDispatchAfterWorkItem()
        profiler.observe(fixture.episode(.interrupted, id: hang.episode.id), onFinished: fixture.onFinished)

        // -- Assert --
        XCTAssertEqual(fixture.inspector.captures, 2)
        XCTAssertEqual(fixture.queue.dispatchAfterWorkItemInvocations.count, 1)
        let payload = try XCTUnwrap(fixture.results.first).get()
        XCTAssertEqual(payload.nodes.map(\.sampleCount), [1])
    }

    func testObserve_whenWorkersShareNamesAndChangeOrder_shouldKeepSeparateTreesByID() throws {
        // -- Arrange --
        let fixture = try Fixture()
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
        let profiler = try fixture.makeProfiler()
        let hang = fixture.episode(.ongoing)
        profiler.observe(hang, onFinished: fixture.onFinished)

        // -- Act --
        firstWorker.name = "renamed worker"
        fixture.inspector.allThreads = [secondWorker, fixture.mainThread, firstWorker]
        fixture.queue.invokeLastDispatchAfterWorkItem()
        profiler.observe(fixture.episode(.recovered, id: hang.episode.id), onFinished: fixture.onFinished)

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
        let fixture = try Fixture()
        let profiler = try fixture.makeProfiler()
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
        profiler.observe(fixture.episode(.ongoing, reporting: false), onFinished: fixture.onFinished)
        for index in 1..<10 {
            frame.instructionAddress = String(format: "0x%x", 0x1000 + index)
            fixture.queue.invokeLastDispatchAfterWorkItem()
        }
        // Repeat the last snapshot at capacity, then try a path that needs new nodes.
        fixture.queue.invokeLastDispatchAfterWorkItem()
        frame.instructionAddress = "0x2000"
        fixture.queue.invokeLastDispatchAfterWorkItem()
        profiler.observe(fixture.episode(.ongoing), onFinished: fixture.onFinished)
        XCTAssertTrue(fixture.results.isEmpty)
        profiler.observe(fixture.episode(.recovered), onFinished: fixture.onFinished)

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
        let fixture = try Fixture()
        let profiler = try fixture.makeProfiler()
        fixture.inspector.allThreads = []
        profiler.observe(fixture.episode(.ongoing, reporting: false), onFinished: fixture.onFinished)

        // -- Act --
        fixture.inspector.allThreads = [fixture.mainThread]
        fixture.date.setSystemUptime(0.25)
        fixture.queue.invokeLastDispatchAfterWorkItem()
        profiler.observe(fixture.episode(.recovered), onFinished: fixture.onFinished)

        // -- Assert --
        XCTAssertEqual(fixture.inspector.captures, 2)
        let payload = try XCTUnwrap(fixture.results.first).get()
        XCTAssertEqual(payload.nodes.map(\.sampleCount), [1])
    }

    func testObserve_whenFirstUnwindIsInFlight_shouldPublishEligibilityAndRecoveryWithoutWaiting() throws {
        // -- Arrange --
        let fixture = try Fixture()
        let persistence = fixture.persistence
        let profiler = try fixture.makeProfiler(maxDuration: 10)
        let hang = fixture.episode(.ongoing)
        let id = SentryHangPersistence.ID(rawValue: hang.episode.id)
        let recovery = fixture.episode(.recovered, id: hang.episode.id)
        let states = Invocations<SentryAppHangEpisode.Outcome>()
        fixture.inspector.onCapture = { [weak profiler, queue = fixture.queue, onFinished = fixture.onFinished] in
            queue.dispatchAsyncExecutesBlock = false
            do {
                states.record(try XCTUnwrap(persistence.readEpisode(id: id)).episode.outcome)
                profiler?.observe(recovery, onFinished: onFinished)
                states.record(try XCTUnwrap(persistence.readEpisode(id: id)).episode.outcome)
            } catch {
                XCTFail("Expected readable evidence during the unwind: \(error)")
            }
        }

        // -- Act --
        profiler.observe(hang, onFinished: fixture.onFinished)
        fixture.queue.invokeLastDispatchAsync()

        // -- Assert --
        XCTAssertEqual(states.invocations, [.ongoing, .recovered])
    }

    func testObserve_whenDiskIsAvailable_shouldPersistSamplesInMappedCollection() throws {
        // -- Arrange --
        let fixture = try Fixture()
        let profiler = try fixture.makeProfiler(maxDuration: 10)
        let id = UUID()

        // -- Act --
        profiler.observe(fixture.episode(.ongoing, id: id), onFinished: fixture.onFinished)
        fixture.date.setSystemUptime(0.25)
        fixture.queue.invokeLastDispatchAfterWorkItem()
        profiler.observe(fixture.episode(.recovered, id: id, duration: .seconds(2)), onFinished: fixture.onFinished)

        // -- Assert --
        let view = try fixture.readCollection(id: .init(rawValue: id))
        XCTAssertEqual(try view.node(at: 0).exclusiveSampleCount, 2)
        XCTAssertEqual(try XCTUnwrap(fixture.results.first).get().nodes.map(\.sampleCount), [2])
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.files.getSentryPathAsURL().appendingPathComponent("app-hang-v3.flamegraph").path))
    }

    func testObserve_whenReportQueueIsBusy_shouldKeepRecordingMappedSamples() throws {
        // -- Arrange --
        let fixture = try Fixture()
        let writer = fixture.reportQueue
        writer.dispatchAsyncExecutesBlock = false
        let profiler = try fixture.makeProfiler(maxDuration: 3)
        let episode = fixture.episode(.ongoing)

        // -- Act --
        profiler.observe(episode, onFinished: fixture.onFinished)
        for second in 1...3 {
            fixture.date.advance(by: 1)
            fixture.date.setSystemUptime(TimeInterval(second))
            fixture.queue.invokeLastDispatchAfterWorkItem()
            profiler.observe(fixture.episode(.ongoing, id: episode.episode.id, duration: .seconds(1 + second)), onFinished: fixture.onFinished)
        }
        profiler.stopSampling()
        XCTAssertTrue(fixture.results.isEmpty)

        // -- Assert --
        XCTAssertEqual(fixture.inspector.captures, 3)
        let id = SentryHangPersistence.ID(rawValue: episode.episode.id)
        XCTAssertEqual(try fixture.persistence.readEpisode(id: id)?.episode.duration, .seconds(4))
        let view = try fixture.readCollection(id: id)
        XCTAssertEqual(try view.node(at: 0).exclusiveSampleCount, 3)
        writer.dispatchAsyncInvocations.invocations.forEach { $0() }
        let record = try XCTUnwrap(fixture.persistence.readEpisode(id: id))
        XCTAssertEqual(record.episode.outcome, .ongoing)
        XCTAssertEqual(record.episode.duration, .seconds(4))
    }

    func testObserve_whenHangOutlastsSampling_shouldKeepUpdatingEpisodeTiming() throws {
        // -- Arrange --
        let fixture = try Fixture()
        let profiler = try fixture.makeProfiler(maxDuration: 0.5)
        let id = UUID()
        profiler.observe(fixture.episode(.ongoing, id: id), onFinished: fixture.onFinished)
        fixture.date.advance(by: 0.5)
        fixture.date.setSystemUptime(0.5)
        fixture.queue.invokeLastDispatchAfterWorkItem()

        // -- Act --
        fixture.date.advance(by: 5.5)
        fixture.date.setSystemUptime(6)
        profiler.observe(fixture.episode(.ongoing, id: id, duration: .seconds(7)), onFinished: fixture.onFinished)

        // -- Assert --
        let record = try XCTUnwrap(fixture.persistence.readEpisode(id: .init(rawValue: id)))
        XCTAssertEqual(record.episode.duration, .seconds(7))
        XCTAssertNotNil(record.profilingStartedAt)
        XCTAssertNotNil(record.profilingEndedAt)
        XCTAssertEqual(fixture.inspector.captures, 1)
    }

    func testObserve_whenNextHangRecoversBeforeSampling_shouldNotReusePreviousProfilingTimes() throws {
        // -- Arrange --
        let fixture = try Fixture()
        let profiler = try fixture.makeProfiler()
        let first = fixture.episode(.ongoing)
        profiler.observe(first, onFinished: fixture.onFinished)
        profiler.observe(fixture.episode(.recovered, id: first.episode.id), onFinished: fixture.onFinished)
        let firstRecord = try XCTUnwrap(fixture.persistence.readEpisode(id: .init(rawValue: first.episode.id)))
        XCTAssertNotNil(firstRecord.profilingStartedAt)
        XCTAssertNotNil(firstRecord.profilingEndedAt)
        fixture.date.advance(by: 10)
        fixture.queue.dispatchAsyncExecutesBlock = false
        let second = fixture.episode(.ongoing, id: UUID())

        // -- Act --
        profiler.observe(second, onFinished: fixture.onFinished)
        profiler.observe(fixture.episode(.recovered, id: second.episode.id), onFinished: fixture.onFinished)

        // -- Assert --
        let secondRecord = try XCTUnwrap(fixture.persistence.readEpisode(id: .init(rawValue: second.episode.id)))
        XCTAssertEqual(secondRecord.episode.outcome, .recovered)
        XCTAssertNil(secondRecord.profilingStartedAt)
        XCTAssertNil(secondRecord.profilingEndedAt)
    }

    func testObserve_whenMappedCollectionCannotBeCreated_shouldRecoverFromMemory() throws {
        // -- Arrange --
        let fixture = try Fixture()
        let store = fixture.store
        let profiler = try fixture.makeProfiler(maxDuration: 10)
        let episode = fixture.episode(.ongoing)
        let id = SentryHangPersistence.ID(rawValue: episode.episode.id)
        let existingDirectory = try fixture.collections.createDirectory(for: id)

        // -- Act --
        profiler.observe(episode, onFinished: fixture.onFinished)
        XCTAssertNil(try fixture.persistence.readEpisode(id: id), "In-memory sampling must not leave restart evidence")
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.files.getSentryPathAsURL().appendingPathComponent("app-hang-v3.plist").path))
        fixture.date.setSystemUptime(0.25)
        fixture.queue.invokeLastDispatchAfterWorkItem()
        profiler.observe(fixture.episode(.recovered, id: episode.episode.id, duration: .seconds(2)), onFinished: fixture.onFinished)

        // -- Assert --
        XCTAssertEqual(try XCTUnwrap(fixture.results.first).get().nodes.map(\.sampleCount), [2])
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: existingDirectory.path).isEmpty)
        XCTAssertThrowsError(try fixture.readCollection(id: id))
        let pending = try XCTUnwrap(store.pendingReports().first)
        XCTAssertEqual(pending.id, episode.episode.id)
        let graph = try XCTUnwrap(store.readDiagnostic(for: pending))
        XCTAssertEqual(graph.nodes.map(\.sampleCount), [2])
        let relaunched = SentryAppHangStore(
            fileManager: fixture.files, runId: SentryCurrentRun().id, crashReporterState: TestSentryCrashReporterState(),
            reportQueue: TestSentryDispatchQueueWrapper(), persistence: SentryDefaultAppHangEpisodePersistence(collections: fixture.collections)
        )
        XCTAssertTrue(relaunched.pendingReports().isEmpty)
        store.complete(pending)
        XCTAssertTrue(store.pendingReports().isEmpty)
    }

    func testObserve_whenHangBecomesReportable_shouldCheckpointTimingWithoutCopyingContext() throws {
        // -- Arrange --
        let fixture = try Fixture()
        let profiler = try fixture.makeProfiler(maxDuration: 10)
        let id = SentryHangPersistence.ID(rawValue: UUID())
        let start = fixture.date.date().addingTimeInterval(-0.25)
        profiler.observe(fixture.episode(.ongoing, id: id.rawValue, duration: .milliseconds(250), reporting: false), onFinished: fixture.onFinished)
        XCTAssertNil(try fixture.persistence.readEpisode(id: id))

        // -- Act --
        fixture.date.advance(by: 0.75)
        profiler.observe(fixture.episode(.ongoing, id: id.rawValue, duration: .seconds(1)), onFinished: fixture.onFinished)
        fixture.date.advance(by: 1)
        profiler.observe(fixture.episode(.ongoing, id: id.rawValue, duration: .seconds(2)), onFinished: fixture.onFinished)

        // -- Assert --
        let record = try XCTUnwrap(fixture.persistence.readEpisode(id: id))
        XCTAssertEqual(record.episode.startedAt, start)
        XCTAssertEqual(record.episode.duration, .seconds(2))
        XCTAssertTrue(record.crashHandlerEnabled)
        let directory = try XCTUnwrap(fixture.collections.existingDirectory(for: id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("context.plist").path))
    }

    func testObserve_whenReportable_shouldPersistUnresolvedAndRecordRecoveryBeforeHandoff() throws {
        // -- Arrange --
        let fixture = try Fixture()
        let writer = fixture.reportQueue
        let store = fixture.store
        let onHandoff = Invocations<SentryAppHangEpisode.Outcome>()
        let profiler = try fixture.makeProfiler(maxDuration: 10)
        let captureHandoff: SentryAppHangProfiler.Completion = { _, _ in
            do {
                let report = try XCTUnwrap(store.pendingReports().first)
                XCTAssertNotNil(store.readDiagnostic(for: report))
                onHandoff.record(report.episode.episode.outcome)
            } catch {
                XCTFail("Expected a persisted episode before handoff: \(error)")
            }
        }
        let id = UUID()

        // -- Act and assert --
        profiler.observe(fixture.episode(.ongoing, id: id, duration: .milliseconds(250), reporting: false), onFinished: fixture.onFinished)
        XCTAssertNil(try fixture.persistence.readEpisode(id: .init(rawValue: id)))
        profiler.observe(fixture.episode(.ongoing, id: id), onFinished: fixture.onFinished)
        let unresolved = try XCTUnwrap(fixture.persistence.readEpisode(id: .init(rawValue: id)))
        XCTAssertEqual(unresolved.episode.outcome, .ongoing)

        writer.dispatchAsyncExecutesBlock = false
        let initialWrites = writer.dispatchAsyncCalled
        fixture.date.setSystemUptime(1)
        fixture.queue.invokeLastDispatchAfterWorkItem()
        fixture.date.setSystemUptime(1.25)
        fixture.queue.invokeLastDispatchAfterWorkItem()
        profiler.observe(fixture.episode(.recovered, id: id, duration: .seconds(2)), onFinished: captureHandoff)

        XCTAssertTrue(onHandoff.isEmpty)
        let view = try fixture.readCollection(id: .init(rawValue: id))
        XCTAssertEqual(try view.node(at: 0).exclusiveSampleCount, 3)
        writer.dispatchAsyncInvocations.invocations.dropFirst(initialWrites).forEach { $0() }
        XCTAssertEqual(onHandoff.first, .recovered)
    }

    func testRemoveObserver_whenCallbackIsInFlight_shouldStopSamplingBeforeDeliveringInterruption() throws {
        // -- Arrange --
        let fixture = try Fixture()
        let delayTracker = TestRunLoopDelayTracker()
        let tracker = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker, options: SentryHangOptions(), dependencies: fixture)
        let callbackStarted = expectation(description: "Ongoing callback started")
        let pollingFinished = expectation(description: "Polling callback returned")
        let resumeCallback = DispatchSemaphore(value: 0)
        let outcomes = Invocations<SentryAppHangEpisode.Outcome>()
        let token = try XCTUnwrap(tracker.addObserver(onDiagnostic: fixture.onFinished) { _, episode in
            if episode.outcome == .ongoing {
                callbackStarted.fulfill()
                _ = resumeCallback.wait(timeout: .now() + 5)
            }
            outcomes.record(episode.outcome)
        })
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
        let fixture = try Fixture()
        let profiler = try fixture.makeProfiler()
        fixture.inspector.allThreads = []
        profiler.observe(fixture.episode(.ongoing), onFinished: fixture.onFinished)

        // -- Act --
        profiler.observe(fixture.episode(.recovered), onFinished: fixture.onFinished)

        // -- Assert --
        guard case .failure(.missingMainThread) = try XCTUnwrap(fixture.results.first) else {
            return XCTFail("Expected a missing main-thread diagnostic")
        }
    }

    private final class Fixture: SentryAppHangTrackerDependencies {
        let files: SentryFileManager
        let collections: SentryDefaultHangCollectionStore
        let persistence: SentryDefaultAppHangEpisodePersistence
        let store: SentryAppHangStore
        var appHangStore: SentryAppHangStore? { store }
        let dispatchQueueWrapper = SentryDispatchQueueWrapper()
        let reportQueue = TestSentryDispatchQueueWrapper()
        let episodeQueue = TestSentryDispatchQueueWrapper()
        var appHangEpisodeProcessingQueue: SentryDispatchQueueWrapper { episodeQueue }
        var appHangStackSamplingQueue: SentryDispatchQueueWrapper { queue }
        private let episodeID = UUID()
        var onFinished: SentryAppHangProfiler.Completion {
            { [results] _, result in results.record(result) }
        }
        let inspector = CountingThreadInspector(options: nil)
        var threadInspector: SentryThreadInspector { inspector }
        let debugImageProvider = SentryDebugImageProvider()
        let date = TestCurrentDateProvider()
        var dateProvider: SentryCurrentDateProvider { date }
        let queue = TestSentryDispatchQueueWrapper()
        let results = Invocations<SentryAppHangProfiler.Diagnostic>()
        let mainThread = SentryThread(threadId: 0)

        init() throws {
            let options = Options()
            options.dsn = "https://test@example.invalid/1"
            options.cacheDirectoryPath = NSTemporaryDirectory().appending(UUID().uuidString)
            files = try SentryFileManager(options: options, dateProvider: date, dispatchQueueWrapper: TestSentryDispatchQueueWrapper())
            let crashReporter = TestSentryCrashReporterState()
            crashReporter.internalInstalled = true
            collections = SentryDefaultHangCollectionStore(fileManager: files)
            persistence = SentryDefaultAppHangEpisodePersistence(collections: collections)
            store = SentryAppHangStore(fileManager: files, runId: SentryCurrentRun().id, crashReporterState: crashReporter, reportQueue: reportQueue, persistence: persistence)
            date.setSystemUptime(0)
            mainThread.isMain = true
            let frame = Frame()
            frame.instructionAddress = "0x1000"
            mainThread.stacktrace = SentryStacktrace(frames: [frame], registers: [:])
            inspector.allThreads = [mainThread]
        }

        deinit {
            inspector.onCapture = nil
            queue.dispatchAsyncInvocations.removeAll()
            reportQueue.dispatchAsyncInvocations.removeAll()
            episodeQueue.dispatchAsyncInvocations.removeAll()
            files.deleteAllFolders()
        }

        func episode(_ outcome: SentryAppHangEpisode.Outcome, id: UUID? = nil, duration: SentryDuration = .seconds(1),
                     sampling: Bool = true, reporting: Bool = true) -> SentryAppHangObservation.Update {
            let observedAt = date.date()
            let episode = SentryAppHangEpisode(
                id: id ?? episodeID, startedAt: observedAt.addingTimeInterval(-duration.timeInterval), observedAt: observedAt,
                foregroundObservationEndedAt: outcome == .ongoing ? nil : observedAt, backgroundedAt: nil,
                duration: duration, outcome: outcome
            )
            return .init(episode: episode, isSamplingEligible: sampling, isReportingEligible: reporting)
        }

        func readCollection(id: SentryHangPersistence.ID) throws -> SentryMmapHangPersistence.ReadView {
            try SentryMmapHangPersistence.openReadView(id: id, maximumCapacities: SentryDefaultAppHangEpisodePersistence.defaultCapacities, store: collections)
        }

        func makeProfiler(maxDuration: TimeInterval = 0.5) throws -> SentryAppHangProfiler {
            try XCTUnwrap(SentryAppHangProfiler(interval: 0.25, maxDuration: maxDuration, dependencies: self))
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
