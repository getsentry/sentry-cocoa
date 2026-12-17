#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
@_spi(Private) import SentryTestUtils
import XCTest

final class SentryAppHangStoreTests: XCTestCase {
    private var fileManager: SentryFileManager!
    private var mappedEpisodes: [UUID: SentryMappedHangEpisode] = [:]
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
        mappedEpisodes.removeAll()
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
        let nextID = UUID()
        XCTAssertNotNil(record(.ongoing, in: relaunched, id: nextID, address: 0x4567))

        // -- Assert --
        XCTAssertEqual(fatal.runId, oldRun.id)
        XCTAssertEqual(fatal.state, .fatal)
        XCTAssertEqual(fatal.startedAt, time.addingTimeInterval(-2))
        XCTAssertEqual(fatal.updatedAt, time)
        XCTAssertEqual(fatal.context.release, "example@1")
        XCTAssertEqual(fatal.context.scope, Data("{\"tags\":{\"origin\":\"old\"}}".utf8))
        let data = try XCTUnwrap(relaunched.readDiagnostic(for: fatal))
        let graph = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let frames = try XCTUnwrap(graph["frames"] as? [[String: Any]])
        let nodes = try XCTUnwrap(graph["nodes"] as? [[String: Any]])
        XCTAssertEqual(frames.compactMap { $0["instruction_addr"] as? String }, ["0x1234"])
        XCTAssertEqual(frames.compactMap { $0["in_app"] as? Bool }, [true])
        XCTAssertEqual(nodes.compactMap { $0["sample_count"] as? Int }, [1])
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
            XCTAssertEqual(resolved?.state, outcome == .recovered ? .recovered : .interrupted)
            XCTAssertNil(fatal)
        }
    }

    func testClassifyPreviousRun_whenLifecycleEvidenceIsInsufficient_shouldNotInferFatality() {
        for reason in ["SDK closed", "terminated", "debugger", "reboot", "crashed", "missing", "unrelated"] {
            // -- Arrange --
            let previous = appState(run: reason == "unrelated" ? SentryCurrentRun() : oldRun, debugging: reason == "debugger")
            if reason == "SDK closed" { previous.isSDKRunning = false }
            if reason == "terminated" { previous.wasTerminated = true }
            if reason != "missing" { fileManager.store(previous) }
            fileManager.moveAppStateToPreviousAppState()
            XCTAssertNotNil(record(.ongoing, in: makeStore(run: oldRun), id: UUID()))
            let current = appState(run: newRun, boot: reason == "reboot" ? time : boot)

            // -- Act --
            let fatal = makeStore(run: newRun).classifyPreviousRun(currentAppState: current, crashedLastLaunch: reason == "crashed")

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
        XCTAssertEqual(record(.backgrounded, in: original)?.state, .backgrounded)
        // The episode's lifecycle evidence wins even if the cached app-state write did not arrive.
        fileManager.moveAppStateToPreviousAppState()

        // -- Act --
        let relaunched = makeStore(run: newRun)
        let fatal = relaunched.classifyPreviousRun(currentAppState: appState(run: newRun), crashedLastLaunch: false)

        // -- Assert --
        XCTAssertNil(fatal)
        XCTAssertFalse(relaunched.pendingReports().contains { $0.state == .fatal })
    }

    func testCapturePending_whenBackgroundedHangRecoveredBeforeLaterKill_shouldReportOnceAsNonFatal() throws {
        // -- Arrange --
        let original = makeStore(run: oldRun)
        let previous = appState(run: oldRun)
        fileManager.store(previous)
        XCTAssertNotNil(record(.ongoing, in: original, address: 0x1234))
        previous.isActive = false
        fileManager.store(previous)
        XCTAssertEqual(record(.backgrounded, in: original)?.state, .backgrounded)
        XCTAssertEqual(record(.recovered, in: original)?.state, .recovered)
        // Model an unrelated foreground termination before handing off the recovered report.
        previous.isActive = true
        fileManager.store(previous)
        fileManager.moveAppStateToPreviousAppState()
        let relaunched = makeStore(run: newRun)
        let sink = TestEventSourceSink()
        let reporter = SentryAppHangReporter(sink: sink, beforeSend: nil)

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
        guard case .appHang(let hint?, let session, _) = report.kind else {
            return XCTFail("Expected a hang with a flame graph")
        }
        XCTAssertNil(session)
        XCTAssertEqual(hint.attachments.map(\.filename), ["flamegraph.json"])
    }

    func testClassifyPreviousRun_whenSDKStateIsMissing_shouldNotTreatLegacyDefaultAsEvidence() throws {
        // -- Arrange --
        let store = makeStore(run: oldRun)
        XCTAssertNotNil(record(.ongoing, in: store))
        var previous = appState(run: oldRun).serialize()
        previous.removeValue(forKey: "is_sdk_running")
        let previousPath = fileManager.getSentryPathAsURL().appendingPathComponent("previous.app.state").path
        XCTAssertTrue(fileManager.write(try JSONSerialization.data(withJSONObject: previous), toPath: previousPath))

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
        let cached = secondRun.previousFatalHang
        let thirdRun = SentryCurrentRun()
        let nextLaunch = makeStore(run: thirdRun).classifyPreviousRun(currentAppState: appState(run: thirdRun), crashedLastLaunch: false)

        // -- Assert --
        XCTAssertNotNil(initial)
        XCTAssertEqual(try XCTUnwrap(initial).id, cached?.id)
        XCTAssertNil(nextLaunch)
    }

    func testPendingReports_whenAppExitsBeforeHandoff_shouldRetainTheClassifiedEpisodeUntilAccepted() throws {
        // -- Arrange --
        let original = makeStore(run: oldRun)
        XCTAssertNotNil(record(.ongoing, in: original, address: 0x1000))
        fileManager.store(appState(run: oldRun))
        fileManager.moveAppStateToPreviousAppState()
        let fatal = try XCTUnwrap(makeStore(run: newRun).classifyPreviousRun(currentAppState: appState(run: newRun), crashedLastLaunch: false))
        let thirdRun = SentryCurrentRun()
        let reopened = makeStore(run: thirdRun)
        XCTAssertNil(reopened.classifyPreviousRun(currentAppState: appState(run: thirdRun), crashedLastLaunch: false))
        let sink = TestEventSourceSink()
        let reporter = SentryAppHangReporter(sink: sink, beforeSend: nil)

        // -- Act and assert --
        sink.isAvailable = false
        reporter.capturePending(from: reopened) { true }
        XCTAssertEqual(reopened.pendingReports().map(\.id), [fatal.id])
        sink.isAvailable = true
        reporter.capturePending(from: reopened) { true }
        XCTAssertEqual(sink.submittedReports.first?.event.eventId, SentryId(uuid: fatal.id))
        XCTAssertTrue(makeStore(run: SentryCurrentRun()).pendingReports().isEmpty)
        XCTAssertTrue(reopened.collections.listCollectionIDs().isEmpty)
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
            let finalizer = PreviousRunSessionFinalizer(
                crashedLastLaunch: crashed,
                activeDurationSinceLastCrash: 0,
                hangEvidence: .v3(fatal: fatal.map { record in
                    (timestamp: record.updatedAt, storeSession: { store.writeSession($0, for: record) })
                }),
                fileManager: fileManager,
                dateProvider: TestCurrentDateProvider()
            )

            // -- Act --
            finalizer.finalizeIfNeeded()

            // -- Assert --
            XCTAssertNil(fileManager.readCurrentSession())
            if crashed {
                XCTAssertEqual(fileManager.readCrashedSession()?.status, .crashed)
            } else {
                XCTAssertNil(fileManager.readCrashedSession())
                XCTAssertEqual(fatal.flatMap { store.readSession(for: $0) }?.status, .abnormal)
            }
        }
    }

    func testCapturePending_whenNativeCrashOverlapsOnlyOneHang_shouldSendDistinctCrashAndHang() throws {
        // -- Arrange --
        let original = makeStore(run: oldRun)
        XCTAssertNotNil(record(.ongoing, in: original, address: 0x1234))
        fileManager.store(appState(run: oldRun))
        fileManager.moveAppStateToPreviousAppState()
        let relaunched = makeStore(run: newRun)
        let sink = TestEventSourceSink()
        let reporter = SentryAppHangReporter(sink: sink, beforeSend: nil)
        XCTAssertNil(relaunched.classifyPreviousRun(currentAppState: appState(run: newRun), crashedLastLaunch: true))

        // -- Act --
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
        reporter.capturePending(from: relaunched) { true }
        reporter.capturePending(from: relaunched) { true }

        // -- Assert --
        XCTAssertEqual(sink.submittedReports.map(\.source), [.crashHandler, .appHangV3])
        let hang = try XCTUnwrap(sink.submittedReports.element(at: 1))
        XCTAssertEqual(hang.event.eventId, SentryId(uuid: episodeId))
        XCTAssertEqual(hang.event.exceptions?.first?.mechanism?.handled, false)
        guard case .appHang(let hint?, let session, _) = hang.kind else { return XCTFail("Expected separate fatal hang") }
        XCTAssertEqual(hint.attachments.map(\.filename), ["flamegraph.json"])
        XCTAssertNil(session, "Only the crash ends the previous session")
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
        XCTAssertNil(relaunched.readDiagnostic(for: fatal))
    }

    func testUpdateObservation_whenSamplingAdvances_shouldPersistElapsedHangDuration() throws {
        // -- Arrange --
        let store = makeStore(run: oldRun)
        XCTAssertNotNil(record(.ongoing, in: store))
        let episode = SentryAppHangEpisode(id: episodeId, duration: .seconds(5), isSamplingEligible: true, isReportingEligible: true, outcome: .ongoing)
        let id = SentryHangPersistence.ID(rawValue: episodeId)

        // -- Act --
        _ = store.record(episode, observedAt: time.addingTimeInterval(3), startedAt: time.addingTimeInterval(-2), timing: .init(), mapped: mappedEpisodes[episodeId]) { [self] in context }

        // -- Assert --
        let updated = try XCTUnwrap(store.readEpisode(id: id))
        XCTAssertEqual(updated.duration, 5)
        XCTAssertEqual(updated.updatedAt, time.addingTimeInterval(3))
    }

    func testClassifyPreviousRun_whenEpisodeVersionIsUnsupported_shouldRetainCollection() throws {
        let store = makeStore(run: oldRun)
        XCTAssertNotNil(record(.ongoing, in: store))
        let id = SentryHangPersistence.ID(rawValue: episodeId)
        let directory = try XCTUnwrap(store.collections.existingDirectory(for: id))
        let url = directory.appendingPathComponent("episode.bin")
        var bytes = try Data(contentsOf: url)
        bytes[0] = 2
        XCTAssertTrue(fileManager.write(bytes, toPath: url.path))
        fileManager.store(appState(run: oldRun))
        fileManager.moveAppStateToPreviousAppState()

        let relaunched = makeStore(run: newRun)
        XCTAssertNil(relaunched.classifyPreviousRun(currentAppState: appState(run: newRun), crashedLastLaunch: false))
        XCTAssertTrue(relaunched.pendingReports().isEmpty)
        XCTAssertNotNil(relaunched.collections.existingDirectory(for: id))
    }

    func testReadEpisode_whenNextTimingSlotIsTorn_shouldOnlyReadPublishedSlot() throws {
        // -- Arrange --
        let store = makeStore(run: oldRun)
        XCTAssertNotNil(record(.ongoing, in: store))
        let id = SentryHangPersistence.ID(rawValue: episodeId)
        let directory = try XCTUnwrap(store.collections.existingDirectory(for: id))
        let url = directory.appendingPathComponent("episode.bin")
        var bytes = try Data(contentsOf: url)
        // v1: 56-byte header, followed by two 64-byte slots. Generation 1 publishes the second slot.
        XCTAssertEqual(bytes.count, 184)
        XCTAssertEqual(Array(bytes.prefix(16)), [1, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0])
        bytes.replaceSubrange(56..<120, with: [UInt8](repeating: 0xff, count: 64))

        // -- Act --
        XCTAssertTrue(fileManager.write(bytes, toPath: url.path))
        let restored = try XCTUnwrap(store.readEpisode(id: id))

        // -- Assert --
        XCTAssertEqual(restored.id, episodeId)
        XCTAssertEqual(restored.runId, oldRun.id)
        XCTAssertEqual(restored.state, .unresolved)
        XCTAssertEqual(restored.updatedAt, time)
        XCTAssertEqual(restored.duration, 2)
    }

    func testClassifyPreviousRun_whenDeviceRebootsAfterRecordedRecovery_shouldNotLoseTheRecoveredReport() throws {
        // -- Arrange --
        let store = makeStore(run: oldRun)
        XCTAssertNotNil(record(.ongoing, in: store, address: 0x1234))
        XCTAssertEqual(record(.recovered, in: store)?.state, .recovered)
        fileManager.store(appState(run: oldRun))
        fileManager.moveAppStateToPreviousAppState()
        let relaunched = makeStore(run: newRun)

        // -- Act --
        let fatal = relaunched.classifyPreviousRun(currentAppState: appState(run: newRun, boot: time), crashedLastLaunch: false)

        // -- Assert --
        XCTAssertNil(fatal)
        let report = try XCTUnwrap(relaunched.pendingReports().first)
        XCTAssertEqual(report.state, .recovered)
        XCTAssertNotNil(relaunched.readDiagnostic(for: report))
    }

    func testPruneCollections_whenOldOrIncomplete_shouldRetainRecentCollections() throws {
        // -- Arrange --
        let store = makeStore(run: newRun)
        let recent = UUID()
        let expired = UUID()
        let incomplete = SentryHangPersistence.ID(rawValue: UUID())
        try writeCollection(in: store, id: recent, address: 0x1234)
        try writeCollection(in: store, id: expired, address: 0x1234, createdAt: time.addingTimeInterval(-31 * 24 * 60 * 60))
        _ = try store.collections.createDirectory(for: incomplete)

        // -- Act --
        store.pruneCollections(now: time)

        // -- Assert --
        XCTAssertEqual(store.collections.listCollectionIDs(), [.init(rawValue: recent)])
    }

    func testClassifyPreviousRun_whenEvidenceIsCorrupt_shouldNotInferFatality() throws {
        // -- Arrange --
        let store = makeStore(run: oldRun)
        XCTAssertNotNil(record(.ongoing, in: store))
        let directory = try XCTUnwrap(store.collections.existingDirectory(for: .init(rawValue: episodeId)))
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
        SentryAppHangStore(fileManager: fileManager, runId: run.id)
    }

    private var context: SentryAppHangRecord.Context {
        .init(release: "example@1", environment: "production", dist: nil, scope: Data("{\"tags\":{\"origin\":\"old\"}}".utf8),
              crashHandlerEnabled: true, inAppIncludes: ["Sample"])
    }

    private func record(_ outcome: SentryAppHangEpisode.Outcome, in store: SentryAppHangStore, id: UUID? = nil,
                        address: UInt64? = nil, parent: SentryHangPersistence.Node.Parent = .root(threadID: 0)) -> SentryAppHangRecord? {
        let id = id ?? episodeId
        do {
            if mappedEpisodes[id] == nil {
                let backend = try createCollection(in: store, id: id, createdAt: time, tracksEpisode: true)
                if let address { try writeSample(to: backend, address: address, parent: parent) }
                mappedEpisodes[id] = try XCTUnwrap(backend.episode)
            }
        } catch {
            XCTFail("Could not create mapped episode: \(error)")
            return nil
        }
        let episode = SentryAppHangEpisode(id: id, duration: .seconds(2), isSamplingEligible: true, isReportingEligible: true, outcome: outcome)
        return store.record(episode, observedAt: time, startedAt: time.addingTimeInterval(-2), timing: .init(), mapped: mappedEpisodes[id]) { [self] in context }
    }

    private func writeCollection(in store: SentryAppHangStore, id: UUID, address: UInt64, createdAt: Date? = nil) throws {
        let backend = try createCollection(in: store, id: id, createdAt: createdAt ?? time, tracksEpisode: false)
        try writeSample(to: backend, address: address, parent: .root(threadID: 0))
    }

    private func createCollection(in store: SentryAppHangStore, id: UUID, createdAt: Date, tracksEpisode: Bool) throws -> SentryMmapHangPersistence {
        try .init(
            id: .init(rawValue: id), createdAt: createdAt, sdkVersion: "1.2.3", capacities: .init(images: 1, frames: 1, nodes: 1, stringBytes: 32),
            store: store.collections, tracksEpisode: tracksEpisode
        )
    }

    private func writeSample(to backend: SentryMmapHangPersistence, address: UInt64, parent: SentryHangPersistence.Node.Parent) throws {
        let image = try backend.appendImage(.init(path: "/app/Sample", debugUUID: nil, loadAddress: address, size: 1, preferredLoadAddress: nil))
        let frame = try backend.appendFrame(.init(instructionAddress: address, imageID: image))
        let node = try backend.appendNode(.init(parent: parent, frameID: frame))
        try backend.recordSample(endingAt: node)
    }
}
