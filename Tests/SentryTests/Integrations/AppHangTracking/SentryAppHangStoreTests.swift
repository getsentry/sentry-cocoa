#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
@_spi(Private) import SentryTestUtils
import XCTest

final class SentryAppHangStoreTests: XCTestCase {
    private var fileManager: SentryFileManager!
    private var collections: SentryDefaultHangCollectionStore { .init(fileManager: fileManager) }
    private var writers: [UUID: SentryMmapHangPersistence] = [:]
    private let boot = Date(timeIntervalSince1970: 1_000)
    private let time = Date(timeIntervalSince1970: 2_000)
    private let oldRun = SentryCurrentRun()
    private let newRun = SentryCurrentRun()
    private let episodeId = UUID()

    override func setUpWithError() throws {
        try super.setUpWithError()
        let options = Options()
        options.dsn = "https://test@example.invalid/1"
        options.cacheDirectoryPath = NSTemporaryDirectory().appending(UUID().uuidString)
        fileManager = try SentryFileManager(options: options, dateProvider: TestCurrentDateProvider(), dispatchQueueWrapper: TestSentryDispatchQueueWrapper())
    }

    override func tearDown() {
        writers.removeAll()
        fileManager?.deleteAllFolders()
        super.tearDown()
    }

    func testClassifyPreviousRun_whenUnresolvedAndActive_shouldPreserveOriginalEvidenceAcrossWrites() throws {
        // -- Arrange --
        let original = makeStore(run: oldRun)
        let previous = appState(run: oldRun)
        XCTAssertNotNil(record(.ongoing, in: original, address: 0x1234))
        fileManager.store(previous)
        fileManager.moveAppStateToPreviousAppState()
        let relaunched = makeStore(run: newRun)
        let current = appState(run: newRun)

        // -- Act --
        let fatal = try XCTUnwrap(relaunched.classifyPreviousRun(currentAppState: current, crashedLastLaunch: false))
        relaunched.restoreReports(now: time)
        let report = try XCTUnwrap(relaunched.pendingReports().first)
        let nextID = UUID()
        XCTAssertNotNil(record(.ongoing, in: relaunched, id: nextID, address: 0x4567))

        // -- Assert --
        XCTAssertEqual(fatal.runId, oldRun.id)
        XCTAssertEqual(fatal.episode.outcome, .ongoing)
        XCTAssertTrue(report.isFatal)
        XCTAssertEqual(fatal.episode.startedAt, time.addingTimeInterval(-2))
        XCTAssertEqual(fatal.episode.observedAt, time)
        XCTAssertEqual(report.id, episodeId)
        XCTAssertEqual(report.episode.runId, oldRun.id)
        let graph = try XCTUnwrap(relaunched.readDiagnostic(for: report))
        XCTAssertEqual(graph.frames.map(\.instructionAddress), ["0x1234"])
        XCTAssertEqual(graph.frames.map(\.inApp), [true])
        XCTAssertEqual(graph.nodes.map(\.sampleCount), [1])
    }

    func testRestoreReports_whenRelaunchExitsAfterClassification_shouldRestoreTheFatalHang() throws {
        // -- Arrange --
        let original = makeStore(run: oldRun)
        XCTAssertNotNil(record(.ongoing, in: original, address: 0x1234))
        let id = SentryHangPersistence.ID(rawValue: episodeId)
        let directory = try XCTUnwrap(collections.existingDirectory(for: id))
        fileManager.store(appState(run: oldRun))
        fileManager.moveAppStateToPreviousAppState()
        let store = makeStore(run: newRun)

        // -- Act --
        XCTAssertNotNil(store.classifyPreviousRun(currentAppState: appState(run: newRun), crashedLastLaunch: false))
        // Exit before the report queue can restore the hang. The next launch rotates the original app state out.
        fileManager.store(appState(run: newRun))
        fileManager.moveAppStateToPreviousAppState()
        let retry = makeStore(run: SentryCurrentRun())
        retry.restoreReports(now: time)

        // -- Assert --
        let report = try XCTUnwrap(retry.pendingReports().first)
        XCTAssertTrue(report.isFatal)
        XCTAssertEqual(report.episode.episode.outcome, .ongoing)
        XCTAssertEqual(report.episode.runId, oldRun.id)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted(),
                       ["episode.bin", "frames.bin", "images.bin", "metadata.bin", "nodes.bin", "strings.bin"])
        retry.complete(report)
        XCTAssertNil(collections.existingDirectory(for: id))
    }

    func testRestoreReports_whenEpisodeDisappears_shouldPreserveClassificationForWatchdog() throws {
        // -- Arrange --
        let store = makeStore(run: oldRun)
        XCTAssertNotNil(record(.ongoing, in: store))
        fileManager.store(appState(run: oldRun))
        fileManager.moveAppStateToPreviousAppState()
        let relaunched = makeStore(run: newRun)
        let fatal = try XCTUnwrap(relaunched.classifyPreviousRun(currentAppState: appState(run: newRun), crashedLastLaunch: false))
        let directory = try XCTUnwrap(collections.existingDirectory(for: .init(rawValue: episodeId)))

        // -- Act --
        fileManager.removeFile(atPath: directory.appendingPathComponent("episode.bin").path)
        relaunched.restoreReports(now: time)

        // -- Assert --
        XCTAssertEqual(fatal.episode.id, episodeId)
        XCTAssertEqual(relaunched.previousFatalHang?.runId, oldRun.id)
        XCTAssertTrue(relaunched.pendingReports().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("episode.bin").path))
    }

    func testClassifyPreviousRun_whenInterruptedOrRecovered_shouldNotInferFatality() {
        for outcome in [SentryAppHangEpisode.Outcome.recovered, .interrupted] {
            // -- Arrange --
            let original = makeStore(run: oldRun)
            let id = UUID()
            XCTAssertNotNil(record(.ongoing, in: original, id: id))
            fileManager.store(appState(run: oldRun))
            fileManager.moveAppStateToPreviousAppState()

            // -- Act --
            let resolved = record(outcome, in: original, id: id)
            let fatal = makeStore(run: newRun).classifyPreviousRun(currentAppState: appState(run: newRun), crashedLastLaunch: false)

            // -- Assert --
            XCTAssertEqual(resolved?.episode.outcome, outcome)
            XCTAssertNil(fatal)
        }
    }

    func testClassifyPreviousRun_whenLifecycleEvidenceIsInsufficient_shouldNotInferFatality() {
        for reason in ["SDK closed", "terminated", "debugger", "reboot", "crashed", "missing", "unrelated", "crash handler disabled"] {
            // -- Arrange --
            let previous = appState(run: reason == "unrelated" ? SentryCurrentRun() : oldRun, debugging: reason == "debugger")
            if reason == "SDK closed" { previous.isSDKRunning = false }
            if reason == "terminated" { previous.wasTerminated = true }
            if reason != "missing" { fileManager.store(previous) }
            fileManager.moveAppStateToPreviousAppState()
            XCTAssertNotNil(record(.ongoing, in: makeStore(run: oldRun), id: UUID(), crashHandlerEnabled: reason != "crash handler disabled"))
            let current = appState(run: newRun, boot: reason == "reboot" ? time : boot)

            // -- Act --
            let relaunched = makeStore(run: newRun)
            let fatal = relaunched.classifyPreviousRun(currentAppState: current, crashedLastLaunch: reason == "crashed")
            relaunched.restoreReports(now: time)

            // -- Assert --
            XCTAssertNil(fatal, reason)
        }
    }

    func testClassifyPreviousRun_whenBackgroundedWithoutObservedRecovery_shouldNotInferFatalHang() throws {
        // -- Arrange --
        let original = makeStore(run: oldRun)
        let previous = appState(run: oldRun)
        fileManager.store(previous)
        XCTAssertNotNil(record(.ongoing, in: original, address: 0x1234))
        XCTAssertEqual(record(.backgrounded, in: original)?.episode.outcome, .backgrounded)
        // The episode's lifecycle evidence wins even if the cached app-state write did not arrive.
        fileManager.moveAppStateToPreviousAppState()

        // -- Act --
        let relaunched = makeStore(run: newRun)
        let fatal = relaunched.classifyPreviousRun(currentAppState: appState(run: newRun), crashedLastLaunch: false)

        // -- Assert --
        XCTAssertNil(fatal)
        relaunched.restoreReports(now: time)
        XCTAssertFalse(relaunched.pendingReports().contains { $0.isFatal })
    }

    func testClassifyPreviousRun_whenLegacyAppStateHasNoRunId_shouldNotInferFatality() throws {
        // -- Arrange --
        let store = makeStore(run: oldRun)
        XCTAssertNotNil(record(.ongoing, in: store))
        var previous = appState(run: oldRun).serialize()
        previous.removeValue(forKey: "run_id")
        previous.removeValue(forKey: "is_sdk_running")
        let previousPath = fileManager.getSentryPathAsURL().appendingPathComponent("previous.app.state").path
        XCTAssertTrue(fileManager.write(try JSONSerialization.data(withJSONObject: previous), toPath: previousPath))
        let decoded = try XCTUnwrap(fileManager.readPreviousAppState())
        XCTAssertTrue(decoded.isSDKRunning)
        XCTAssertNil(decoded.runId)

        // -- Act --
        let fatal = makeStore(run: newRun).classifyPreviousRun(currentAppState: appState(run: newRun), crashedLastLaunch: false)

        // -- Assert --
        XCTAssertNil(fatal)
    }

    func testClassifyPreviousRun_whenEvidenceWasConsumed_shouldNotInferItAgain() throws {
        // -- Arrange --
        XCTAssertNotNil(record(.ongoing, in: makeStore(run: oldRun)))
        fileManager.store(appState(run: oldRun))
        fileManager.moveAppStateToPreviousAppState()
        let secondRun = makeStore(run: newRun)
        let secondAppState = appState(run: newRun)

        // -- Act --
        let initial = secondRun.classifyPreviousRun(currentAppState: secondAppState, crashedLastLaunch: false)
        secondRun.restoreReports(now: time)
        let cached = secondRun.previousFatalHang
        let thirdRun = SentryCurrentRun()
        let nextLaunch = makeStore(run: thirdRun).classifyPreviousRun(currentAppState: appState(run: thirdRun), crashedLastLaunch: false)

        // -- Assert --
        XCTAssertNotNil(initial)
        XCTAssertEqual(try XCTUnwrap(initial).episode.id, cached?.episode.id)
        XCTAssertNil(nextLaunch)
    }

    func testFinalizeIfNeeded_whenHangIsFatal_shouldEndSessionAsAbnormalUnlessCrashWasRecorded() {
        for crashed in [false, true] {
            // -- Arrange --
            let session = SentrySession(releaseName: "example@1", distinctId: "user")
            fileManager.storeCurrentSession(session)
            XCTAssertNotNil(record(.ongoing, in: makeStore(run: oldRun), id: UUID()))
            fileManager.store(appState(run: oldRun))
            fileManager.moveAppStateToPreviousAppState()
            let store = makeStore(run: newRun)
            let current = appState(run: newRun)
            let fatal = store.classifyPreviousRun(currentAppState: current, crashedLastLaunch: crashed)
            #if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
            let finalizer = PreviousRunSessionFinalizer(
                crashedLastLaunch: crashed,
                activeDurationSinceLastCrash: 0,
                watchdogTerminationLogic: nil,
                hangEvidence: .v3(fatalAt: fatal?.episode.observedAt),
                fileManager: fileManager,
                dateProvider: TestCurrentDateProvider()
            )
            #else
            let finalizer = PreviousRunSessionFinalizer(
                crashedLastLaunch: crashed,
                activeDurationSinceLastCrash: 0,
                hangEvidence: .v3(fatalAt: fatal?.episode.observedAt),
                fileManager: fileManager,
                dateProvider: TestCurrentDateProvider()
            )
            #endif

            // -- Act --
            finalizer.finalizeIfNeeded()

            // -- Assert --
            XCTAssertNil(fileManager.readCurrentSession())
            if crashed {
                XCTAssertEqual(fileManager.readCrashedSession()?.status, .crashed)
            } else {
                XCTAssertNil(fileManager.readCrashedSession())
                XCTAssertEqual(fileManager.readAbnormalSession()?.status, .abnormal)
            }
        }
    }

    func testCapturePending_whenBackgroundedHangRecoveredBeforeLaterKill_shouldReportOnceAsNonFatal() throws {
        // -- Arrange --
        let original = makeStore(run: oldRun)
        let previous = appState(run: oldRun)
        fileManager.store(previous)
        XCTAssertNotNil(record(.ongoing, in: original, address: 0x1234))
        previous.isActive = false
        fileManager.store(previous)
        XCTAssertEqual(record(.backgrounded, in: original)?.episode.outcome, .backgrounded)
        XCTAssertEqual(record(.recovered, in: original)?.episode.outcome, .recovered)
        // Model an unrelated foreground termination before handing off the recovered report.
        previous.isActive = true
        fileManager.store(previous)
        fileManager.moveAppStateToPreviousAppState()
        let relaunched = makeStore(run: newRun)
        let sink = TestEventSourceSink()
        let reporter = SentryAppHangReporter(sink: sink, fileManager: fileManager, currentRunId: newRun.id)

        // -- Act --
        let fatal = relaunched.classifyPreviousRun(currentAppState: appState(run: newRun), crashedLastLaunch: false)
        reporter.capturePending(from: relaunched) { true }
        reporter.capturePending(from: relaunched) { true }

        // -- Assert --
        XCTAssertNil(fatal)
        XCTAssertEqual(sink.submittedReports.count, 1)
        let report = try XCTUnwrap(sink.submittedReports.first)
        XCTAssertEqual(report.event.eventId, SentryId(uuid: episodeId))
        XCTAssertEqual(report.event.level, .error)
        let mechanism = try XCTUnwrap(report.event.exceptions?.first?.mechanism)
        XCTAssertEqual(mechanism.type, "AppHangV3")
        XCTAssertEqual(mechanism.handled?.boolValue, true)
        guard case .appHang(let hint?, let session) = report.kind else {
            return XCTFail("Expected a hang with a flame graph")
        }
        XCTAssertNil(session)
        XCTAssertEqual(hint.attachments.map(\.filename), ["flamegraph.json"])
    }

    func testPendingReports_whenAppExitsBeforeHandoff_shouldRetainTheClassifiedEpisodeUntilAccepted() throws {
        // -- Arrange --
        let original = makeStore(run: oldRun)
        XCTAssertNotNil(record(.ongoing, in: original, address: 0x1000))
        fileManager.store(appState(run: oldRun))
        fileManager.moveAppStateToPreviousAppState()
        let relaunched = makeStore(run: newRun)
        let fatal = try XCTUnwrap(relaunched.classifyPreviousRun(currentAppState: appState(run: newRun), crashedLastLaunch: false))
        let session = SentrySession(releaseName: "example@1", distinctId: "user")
        session.endAbnormal(withTimestamp: fatal.episode.observedAt)
        session.abnormalMechanism = "anr_foreground"
        fileManager.storeAbnormalSession(session)
        relaunched.restoreReports(now: time)
        let thirdRun = SentryCurrentRun()
        let reopened = makeStore(run: thirdRun)
        XCTAssertNil(reopened.classifyPreviousRun(currentAppState: appState(run: thirdRun), crashedLastLaunch: false))
        let sink = TestEventSourceSink()
        let reporter = SentryAppHangReporter(sink: sink, fileManager: fileManager, currentRunId: thirdRun.id)

        // -- Act and assert --
        sink.isAvailable = false
        reporter.capturePending(from: reopened) { true }
        XCTAssertEqual(reopened.pendingReports().map(\.id), [fatal.episode.id])
        XCTAssertNotNil(fileManager.readAbnormalSession())
        sink.isAvailable = true
        reporter.capturePending(from: reopened) { true }
        XCTAssertEqual(sink.submittedReports.first?.event.eventId, SentryId(uuid: fatal.episode.id))
        XCTAssertNil(fileManager.readAbnormalSession())
        guard case .appHang(_, let submittedSession) = try XCTUnwrap(sink.submittedReports.first).kind else {
            return XCTFail("Expected a hang with its abnormal session")
        }
        XCTAssertEqual(submittedSession?.sessionId, session.sessionId)
        XCTAssertTrue(makeStore(run: SentryCurrentRun()).pendingReports().isEmpty)
        XCTAssertTrue(collections.listCollectionIDs().isEmpty)
    }

    func testCapturePending_whenNativeCrashOverlapsOnlyOneHang_shouldSendDistinctCrashAndHang() throws {
        // -- Arrange --
        let original = makeStore(run: oldRun)
        XCTAssertNotNil(record(.ongoing, in: original, address: 0x1234))
        fileManager.store(appState(run: oldRun))
        fileManager.moveAppStateToPreviousAppState()
        let relaunched = makeStore(run: newRun)
        let sink = TestEventSourceSink()
        let reporter = SentryAppHangReporter(sink: sink, fileManager: fileManager, currentRunId: newRun.id)
        XCTAssertNil(relaunched.classifyPreviousRun(currentAppState: appState(run: newRun), crashedLastLaunch: true))
        let unrelatedSession = SentrySession(releaseName: "example@1", distinctId: "user")
        unrelatedSession.endAbnormal(withTimestamp: time.addingTimeInterval(-60))
        unrelatedSession.abnormalMechanism = "anr_foreground"
        fileManager.storeAbnormalSession(unrelatedSession)

        // -- Act --
        relaunched.restoreReports(now: time)
        relaunched.classifyCrash(runId: newRun.id, timestamp: time)
        relaunched.classifyCrash(runId: oldRun.id, timestamp: time.addingTimeInterval(30))
        XCTAssertTrue(relaunched.pendingReports().isEmpty)
        let source = SentryCrashHandlerEventSource(sink: sink) { runId, timestamp in
            relaunched.classifyCrash(runId: runId, timestamp: timestamp)
        }
        let crash = Event(level: .fatal)
        crash.timestamp = time
        let rawReport: [String: Any] = ["user": [SentryCurrentRun.userInfoKey: oldRun.id.rawValue],
                                        "report": ["timestamp": time.timeIntervalSince1970]]
        XCTAssertEqual(source.submit(crash, crashReport: rawReport, isRetainedOnFailure: false) { true }, .accepted)
        XCTAssertNil(relaunched.previousFatalHang, "Crash overlap must not affect session or watchdog classification")
        let reopened = makeStore(run: SentryCurrentRun())
        XCTAssertEqual(reopened.pendingReports().map(\.id), [episodeId], "The confirmed hang survives a relaunch before capture")
        reporter.capturePending(from: relaunched) { true }
        reporter.capturePending(from: relaunched) { true }

        // -- Assert --
        XCTAssertEqual(sink.submittedReports.map(\.source), [.crashHandler, .appHangV3])
        let hang = try XCTUnwrap(sink.submittedReports.element(at: 1))
        XCTAssertEqual(hang.event.eventId, SentryId(uuid: episodeId))
        XCTAssertEqual(hang.event.exceptions?.first?.mechanism?.handled, false)
        guard case .appHang(let hint?, let session) = hang.kind else { return XCTFail("Expected separate fatal hang") }
        XCTAssertEqual(hint.attachments.map(\.filename), ["flamegraph.json"])
        XCTAssertNil(session, "Only the crash ends the previous session")
        XCTAssertEqual(fileManager.readAbnormalSession()?.sessionId, unrelatedSession.sessionId)
    }

    func testReadDiagnostic_whenMappedTreeIsInvalid_shouldDropTheDiagnosticNotTheOutcome() throws {
        // -- Arrange --
        let store = makeStore(run: oldRun)
        XCTAssertNotNil(record(.ongoing, in: store, address: 0x1234, parent: .node(.init(rawValue: 0))))
        fileManager.store(appState(run: oldRun))
        fileManager.moveAppStateToPreviousAppState()
        let relaunched = makeStore(run: newRun)

        // -- Act and assert --
        let fatal = try XCTUnwrap(relaunched.classifyPreviousRun(currentAppState: appState(run: newRun), crashedLastLaunch: false))
        relaunched.restoreReports(now: time)
        let report = try XCTUnwrap(relaunched.pendingReports().first)
        XCTAssertEqual(report.id, fatal.episode.id)
        XCTAssertNil(relaunched.readDiagnostic(for: report))
    }

    func testReadEpisode_whenProgressIsPublished_shouldUseLatestDurationAndTimestamp() throws {
        // -- Arrange --
        let store = makeStore(run: oldRun)
        XCTAssertNotNil(record(.ongoing, in: store))
        let episode = SentryAppHangEpisode(
            id: episodeId, startedAt: time.addingTimeInterval(-2), observedAt: time.addingTimeInterval(3),
            foregroundObservationEndedAt: nil, backgroundedAt: nil,
            duration: .seconds(5), outcome: .ongoing
        )
        let id = SentryHangPersistence.ID(rawValue: episodeId)

        // -- Act --
        let file = try XCTUnwrap(writers[episodeId])
        try file.publishEpisode(.init(episode: episode, runId: store.runId, crashHandlerEnabled: true, profilingStartedAt: nil, profilingEndedAt: nil))

        // -- Assert --
        let updated = try XCTUnwrap(readEpisode(id: id))
        XCTAssertEqual(updated.episode.duration, .seconds(5))
        XCTAssertEqual(updated.episode.observedAt, time.addingTimeInterval(3))
    }

    func testPublish_whenRunIdIsInvalid_shouldRejectUpdateAndLeaveEpisodeUnpublished() throws {
        // -- Arrange --
        let backend = try createCollection(id: episodeId, createdAt: time)
        let episode = SentryAppHangEpisode(
            id: episodeId, startedAt: time.addingTimeInterval(-2), observedAt: time,
            foregroundObservationEndedAt: nil, backgroundedAt: nil, duration: .seconds(2), outcome: .ongoing
        )
        let update = SentryHangPersistence.Episode(
            episode: episode, runId: .init(rawValue: "not-a-uuid"), crashHandlerEnabled: true,
            profilingStartedAt: nil, profilingEndedAt: nil
        )

        // -- Act and assert --
        XCTAssertThrowsError(try backend.publishEpisode(update)) {
            XCTAssertEqual($0 as? SentryHangPersistence.WriteError, .invalidRunID)
        }
        XCTAssertNil(try readEpisode(id: .init(rawValue: episodeId)))
    }

    func testClassifyPreviousRun_whenEpisodeVersionIsUnsupported_shouldRetainCollection() throws {
        // -- Arrange --
        let store = makeStore(run: oldRun)
        XCTAssertNotNil(record(.ongoing, in: store))
        let id = SentryHangPersistence.ID(rawValue: episodeId)
        let directory = try XCTUnwrap(collections.existingDirectory(for: id))
        let url = directory.appendingPathComponent("episode.bin")
        var bytes = try Data(contentsOf: url)
        bytes[4] = 4 // Change the version without touching the magic.
        XCTAssertTrue(fileManager.write(bytes, toPath: url.path))
        fileManager.store(appState(run: oldRun))
        fileManager.moveAppStateToPreviousAppState()

        // -- Act --
        let relaunched = makeStore(run: newRun)
        let fatal = relaunched.classifyPreviousRun(currentAppState: appState(run: newRun), crashedLastLaunch: false)
        relaunched.restoreReports(now: time)

        // -- Assert --
        XCTAssertNil(fatal)
        XCTAssertTrue(relaunched.pendingReports().isEmpty)
        XCTAssertNotNil(collections.existingDirectory(for: id))
    }

    func testReadEpisode_whenFatalFlagsContradictObservation_shouldRejectCheckpoint() throws {
        for (outcome, flags) in [(SentryAppHangEpisode.Outcome.recovered, UInt8(3)), (.ongoing, 2), (.ongoing, 0x80)] {
            // -- Arrange --
            let store = makeStore(run: oldRun)
            let id = SentryHangPersistence.ID(rawValue: UUID())
            XCTAssertNotNil(record(outcome, in: store, id: id.rawValue))
            writers[id.rawValue] = nil
            let directory = try XCTUnwrap(collections.existingDirectory(for: id))
            let url = directory.appendingPathComponent("episode.bin")
            var bytes = try Data(contentsOf: url)

            // -- Act --
            // V1 header flags at offset 56. A fatal hang requires an ongoing episode and crash handling.
            bytes[56] = flags
            try bytes.write(to: url)

            // -- Assert --
            XCTAssertThrowsError(try readEpisode(id: id)) {
                XCTAssertEqual($0 as? SentryHangMappedStorageError, .invalidLayout)
            }
        }
    }

    func testReadEpisode_whenNextTimingSlotIsTorn_shouldOnlyReadPublishedSlot() throws {
        // -- Arrange --
        let store = makeStore(run: oldRun)
        XCTAssertNotNil(record(.ongoing, in: store))
        let id = SentryHangPersistence.ID(rawValue: episodeId)
        let directory = try XCTUnwrap(collections.existingDirectory(for: id))
        let url = directory.appendingPathComponent("episode.bin")
        var bytes = try Data(contentsOf: url)
        // Generation 1 publishes the second slot. Damage only the unpublished first slot.
        XCTAssertEqual(bytes.count, 192)
        XCTAssertEqual(Array(bytes.prefix(16)), [0x53, 0x48, 0x45, 0x50, 1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0])
        bytes.replaceSubrange(64..<128, with: [UInt8](repeating: 0xff, count: 64))

        // -- Act --
        XCTAssertTrue(fileManager.write(bytes, toPath: url.path))
        let restored = try XCTUnwrap(readEpisode(id: id))

        // -- Assert --
        XCTAssertEqual(restored.episode.id, episodeId)
        XCTAssertEqual(restored.runId, oldRun.id)
        XCTAssertEqual(restored.episode.outcome, .ongoing)
        XCTAssertEqual(restored.episode.observedAt, time)
        XCTAssertEqual(restored.episode.duration, .seconds(2))
    }

    func testClassifyPreviousRun_whenDeviceRebootsAfterRecordedRecovery_shouldNotLoseTheRecoveredReport() throws {
        // -- Arrange --
        let store = makeStore(run: oldRun)
        XCTAssertNotNil(record(.ongoing, in: store, address: 0x1234))
        XCTAssertEqual(record(.recovered, in: store)?.episode.outcome, .recovered)
        fileManager.store(appState(run: oldRun))
        fileManager.moveAppStateToPreviousAppState()
        let relaunched = makeStore(run: newRun)

        // -- Act --
        let fatal = relaunched.classifyPreviousRun(currentAppState: appState(run: newRun, boot: time), crashedLastLaunch: false)

        // -- Assert --
        XCTAssertNil(fatal)
        relaunched.restoreReports(now: time)
        let report = try XCTUnwrap(relaunched.pendingReports().first)
        XCTAssertEqual(report.episode.episode.outcome, .recovered)
        XCTAssertNotNil(relaunched.readDiagnostic(for: report))
    }

    func testPruneCollections_whenOldOrIncomplete_shouldRetainRecentCollections() throws {
        // -- Arrange --
        let persistence = SentryDefaultAppHangEpisodePersistence(collections: collections)
        let recent = UUID()
        let expired = UUID()
        let incomplete = SentryHangPersistence.ID(rawValue: UUID())
        try writeCollection(id: recent, address: 0x1234)
        try writeCollection(id: expired, address: 0x1234, createdAt: time.addingTimeInterval(-31 * 24 * 60 * 60))
        _ = try collections.createDirectory(for: incomplete)

        // -- Act --
        let retained = persistence.pruneCollections(before: time.addingTimeInterval(-30 * 24 * 60 * 60))

        // -- Assert --
        XCTAssertEqual(retained, [.init(rawValue: recent)])
        XCTAssertEqual(collections.listCollectionIDs(), [.init(rawValue: recent)])
    }

    func testClassifyPreviousRun_whenEvidenceIsCorrupt_shouldNotInferFatality() throws {
        // -- Arrange --
        let store = makeStore(run: oldRun)
        XCTAssertNotNil(record(.ongoing, in: store))
        let directory = try XCTUnwrap(collections.existingDirectory(for: .init(rawValue: episodeId)))
        XCTAssertTrue(fileManager.write(Data("invalid metadata".utf8), toPath: directory.appendingPathComponent("episode.bin").path))
        fileManager.store(appState(run: oldRun))
        fileManager.moveAppStateToPreviousAppState()

        // -- Act --
        let fatal = makeStore(run: newRun).classifyPreviousRun(currentAppState: appState(run: newRun), crashedLastLaunch: false)

        // -- Assert --
        XCTAssertNil(fatal)
    }

    private func appState(run: SentryCurrentRun, debugging: Bool = false, boot: Date? = nil) -> SentryAppState {
        #if os(macOS)
        let vendorId: String? = nil
        #else
        let vendorId = "sample-vendor"
        #endif
        let state = SentryAppState(releaseName: "example@1", osVersion: "1", vendorId: vendorId, isDebugging: debugging, systemBootTimestamp: boot ?? self.boot, runId: run.id)
        state.isActive = true
        return state
    }

    private func makeStore(run: SentryCurrentRun) -> SentryAppHangStore {
        let queue = TestSentryDispatchQueueWrapper()
        addTeardownBlock { queue.dispatchAsyncInvocations.removeAll() }
        return SentryAppHangStore(
            fileManager: fileManager, runId: run.id, crashReporterState: TestSentryCrashReporterState(), reportQueue: queue,
            persistence: SentryDefaultAppHangEpisodePersistence(collections: collections)
        )
    }

    private func record(_ outcome: SentryAppHangEpisode.Outcome, in store: SentryAppHangStore, id: UUID? = nil,
                        address: UInt64? = nil, crashHandlerEnabled: Bool = true, parent: SentryHangPersistence.Node.Parent = .root(threadID: 0)) -> SentryHangPersistence.Episode? {
        let id = id ?? episodeId
        let episode = SentryAppHangEpisode(
            id: id, startedAt: time.addingTimeInterval(-2), observedAt: time,
            foregroundObservationEndedAt: outcome == .ongoing ? nil : time, backgroundedAt: outcome == .backgrounded ? time : nil,
            duration: .seconds(2), outcome: outcome
        )
        let record = SentryHangPersistence.Episode(episode: episode, runId: store.runId, crashHandlerEnabled: crashHandlerEnabled, profilingStartedAt: nil, profilingEndedAt: nil)
        do {
            if writers[id] == nil {
                let backend = try createCollection(id: id, createdAt: time)
                if let address { try writeSample(to: backend, address: address, parent: parent) }
                writers[id] = backend
            }
            let file = try XCTUnwrap(writers[id])
            try file.publishEpisode(record)
            return try readEpisode(id: .init(rawValue: id))
        } catch {
            XCTFail("Could not create mapped episode: \(error)")
            return nil
        }
    }

    private func writeCollection(id: UUID, address: UInt64, createdAt: Date? = nil) throws {
        let backend = try createCollection(id: id, createdAt: createdAt ?? time)
        try writeSample(to: backend, address: address, parent: .root(threadID: 0))
    }

    private func createCollection(id: UUID, createdAt: Date) throws -> SentryMmapHangPersistence {
        try .init(
            id: .init(rawValue: id), createdAt: createdAt, sdkVersion: "1.2.3", capacities: .init(images: 1, frames: 1, nodes: 1, stringBytes: 32),
            store: collections
        )
    }

    private func readEpisode(id: SentryHangPersistence.ID) throws -> SentryHangPersistence.Episode? {
        try SentryMmapHangPersistence.readEpisode(id: id, store: collections)
    }

    private func writeSample(to backend: SentryMmapHangPersistence, address: UInt64, parent: SentryHangPersistence.Node.Parent) throws {
        let image = try backend.appendImage(.init(path: "/app/Sample", debugUUID: nil, loadAddress: address, size: 1, preferredLoadAddress: nil, inApp: true))
        let frame = try backend.appendFrame(.init(instructionAddress: address, imageID: image))
        let node = try backend.appendNode(.init(parent: parent, frameID: frame))
        try backend.recordSample(endingAt: node)
    }
}
