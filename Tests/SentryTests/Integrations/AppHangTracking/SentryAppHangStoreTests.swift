#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
@_spi(Private) import SentryTestUtils
import XCTest

final class SentryAppHangStoreTests: XCTestCase {
    private var fileManager: SentryFileManager!
    private var episodeFiles: [UUID: SentryMmapHangPersistence.Episode] = [:]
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
        episodeFiles.removeAll()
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
        let queue = TestSentryDispatchQueueWrapper()
        queue.dispatchAsyncExecutesBlock = false
        let relaunched = SentryAppHangStore(fileManager: fileManager, runId: newRun.id, reportQueue: queue)
        let current = appState(run: newRun)

        // -- Act --
        let fatal = try XCTUnwrap(relaunched.classifyPreviousRun(currentAppState: current, crashedLastLaunch: false))
        relaunched.restoreReports(now: time)
        XCTAssertTrue(relaunched.pendingReports().isEmpty)
        queue.invokeLastDispatchAsync()
        let report = try XCTUnwrap(relaunched.pendingReports().first)
        let nextID = UUID()
        XCTAssertNotNil(record(.ongoing, in: relaunched, id: nextID, address: 0x4567))

        // -- Assert --
        XCTAssertEqual(fatal.runId, oldRun.id)
        XCTAssertEqual(fatal.state, .fatal)
        XCTAssertEqual(fatal.startedAt, time.addingTimeInterval(-2))
        XCTAssertEqual(fatal.updatedAt, time)
        XCTAssertEqual(report.context.release, "example@1")
        XCTAssertEqual(report.context.scope, Data("{\"tags\":{\"origin\":\"old\"}}".utf8))
        let graph = try XCTUnwrap(relaunched.readDiagnostic(for: report))
        XCTAssertEqual(graph.frames.map(\.instructionAddress), ["0x1234"])
        XCTAssertEqual(graph.frames.map(\.inApp), [true])
        XCTAssertEqual(graph.nodes.map(\.sampleCount), [1])
    }

    func testClassifyPreviousRun_whenContextIsMissing_shouldStillIdentifyFatalHang() throws {
        // -- Arrange --
        let store = makeStore(run: oldRun)
        XCTAssertNotNil(record(.ongoing, in: store))
        let directory = try XCTUnwrap(store.collections.existingDirectory(for: .init(rawValue: episodeId)))
        fileManager.removeFile(atPath: directory.appendingPathComponent("context.plist").path)
        fileManager.store(appState(run: oldRun))
        fileManager.moveAppStateToPreviousAppState()
        let relaunched = makeStore(run: newRun)

        // -- Act --
        let fatal = relaunched.classifyPreviousRun(currentAppState: appState(run: newRun), crashedLastLaunch: false)
        relaunched.restoreReports(now: time)

        // -- Assert --
        XCTAssertEqual(fatal?.id, episodeId)
        XCTAssertEqual(relaunched.previousFatalHang?.runId, oldRun.id)
    }

    func testClassifyPreviousRun_whenStagingFails_shouldStillIdentifyFatalHang() throws {
        // -- Arrange --
        let store = makeStore(run: oldRun)
        XCTAssertNotNil(record(.ongoing, in: store))
        let directory = try XCTUnwrap(store.collections.existingDirectory(for: .init(rawValue: episodeId)))
        try SentryFileManager.createDirectory(atPath: directory.appendingPathComponent("report.plist").path)
        fileManager.store(appState(run: oldRun))
        fileManager.moveAppStateToPreviousAppState()
        let relaunched = makeStore(run: newRun)

        // -- Act --
        let fatal = relaunched.classifyPreviousRun(currentAppState: appState(run: newRun), crashedLastLaunch: false)
        relaunched.restoreReports(now: time)

        // -- Assert --
        XCTAssertEqual(fatal?.id, episodeId)
        XCTAssertEqual(relaunched.previousFatalHang?.runId, oldRun.id)
        XCTAssertTrue(relaunched.pendingReports().isEmpty)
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
        XCTAssertEqual(record(.backgrounded, in: original)?.state, .backgrounded)
        // The episode's lifecycle evidence wins even if the cached app-state write did not arrive.
        fileManager.moveAppStateToPreviousAppState()

        // -- Act --
        let relaunched = makeStore(run: newRun)
        let fatal = relaunched.classifyPreviousRun(currentAppState: appState(run: newRun), crashedLastLaunch: false)

        // -- Assert --
        XCTAssertNil(fatal)
        relaunched.restoreReports(now: time)
        XCTAssertFalse(relaunched.pendingReports().contains { $0.record.state == .fatal })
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
        XCTAssertEqual(try XCTUnwrap(initial).id, cached?.id)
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
            let finalizer = PreviousRunSessionFinalizer(
                crashedLastLaunch: crashed,
                activeDurationSinceLastCrash: 0,
                hangEvidence: .v3(store: store, current: { current }),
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
                XCTAssertEqual(fileManager.readAbnormalSession()?.status, .abnormal)
            }
        }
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
        XCTAssertEqual(report.record.id, fatal.id)
        XCTAssertNil(relaunched.readDiagnostic(for: report))
    }

    func testReadEpisode_whenProgressIsPublished_shouldUseLatestDurationAndTimestamp() throws {
        // -- Arrange --
        let store = makeStore(run: oldRun)
        XCTAssertNotNil(record(.ongoing, in: store))
        let episode = SentryAppHangEpisode(
            id: episodeId, startedAt: time.addingTimeInterval(-2), observedAt: time.addingTimeInterval(3),
            foregroundObservationEndedAt: nil, backgroundedAt: nil,
            duration: .seconds(5), isSamplingEligible: true, isReportingEligible: true, outcome: .ongoing
        )
        let id = SentryHangPersistence.ID(rawValue: episodeId)

        // -- Act --
        let file = try XCTUnwrap(episodeFiles[episodeId])
        try file.publish(.init(episode: episode, runId: store.runId, crashHandlerEnabled: true, profiling: (nil, nil)))

        // -- Assert --
        let updated = try XCTUnwrap(store.readEpisode(id: id))
        XCTAssertEqual(updated.duration, 5)
        XCTAssertEqual(updated.updatedAt, time.addingTimeInterval(3))
    }

    func testPublish_whenRunIdIsInvalid_shouldRejectUpdateAndLeaveEpisodeUnpublished() throws {
        // -- Arrange --
        let store = makeStore(run: oldRun)
        let backend = try createCollection(in: store, id: episodeId, createdAt: time)
        let update = SentryAppHangRecord(
            id: episodeId, runId: .init(rawValue: "not-a-uuid"), startedAt: time.addingTimeInterval(-2),
            crashHandlerEnabled: true, updatedAt: time, duration: 2, state: .unresolved, timing: .init()
        )

        // -- Act and assert --
        XCTAssertThrowsError(try backend.episode.publish(update)) {
            XCTAssertEqual($0 as? SentryHangPersistence.WriteError, .invalidRunID)
        }
        XCTAssertNil(try store.readEpisode(id: .init(rawValue: episodeId)))
    }

    func testClassifyPreviousRun_whenEpisodeVersionIsUnsupported_shouldRetainCollection() throws {
        // -- Arrange --
        let store = makeStore(run: oldRun)
        XCTAssertNotNil(record(.ongoing, in: store))
        let id = SentryHangPersistence.ID(rawValue: episodeId)
        let directory = try XCTUnwrap(store.collections.existingDirectory(for: id))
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
        // Generation 1 publishes the second slot. Damage only the unpublished first slot.
        XCTAssertEqual(bytes.count, 192)
        XCTAssertEqual(Array(bytes.prefix(16)), [0x53, 0x48, 0x45, 0x50, 3, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0])
        bytes.replaceSubrange(64..<128, with: [UInt8](repeating: 0xff, count: 64))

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
        relaunched.restoreReports(now: time)
        let report = try XCTUnwrap(relaunched.pendingReports().first)
        XCTAssertEqual(report.record.state, .recovered)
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
        SentryAppHangStore(fileManager: fileManager, runId: run.id, reportQueue: TestSentryDispatchQueueWrapper())
    }

    private var context: SentryAppHangReport.Context {
        .init(release: "example@1", environment: "production", dist: nil, scope: Data("{\"tags\":{\"origin\":\"old\"}}".utf8),
              inAppIncludes: ["Sample"])
    }

    private func record(_ outcome: SentryAppHangEpisode.Outcome, in store: SentryAppHangStore, id: UUID? = nil,
                        address: UInt64? = nil, crashHandlerEnabled: Bool = true, parent: SentryHangPersistence.Node.Parent = .root(threadID: 0)) -> SentryAppHangRecord? {
        let id = id ?? episodeId
        let episode = SentryAppHangEpisode(
            id: id, startedAt: time.addingTimeInterval(-2), observedAt: time,
            foregroundObservationEndedAt: outcome == .ongoing ? nil : time, backgroundedAt: outcome == .backgrounded ? time : nil,
            duration: .seconds(2), isSamplingEligible: true, isReportingEligible: true, outcome: outcome
        )
        let record = SentryAppHangRecord(episode: episode, runId: store.runId, crashHandlerEnabled: crashHandlerEnabled, profiling: (nil, nil))
        do {
            if episodeFiles[id] == nil {
                let backend = try createCollection(in: store, id: id, createdAt: time)
                if let address { try writeSample(to: backend, address: address, parent: parent) }
                episodeFiles[id] = backend.episode
                XCTAssertTrue(store.write(context, named: "context.plist", id: id))
            }
            let file = try XCTUnwrap(episodeFiles[id])
            try file.publish(record)
            return try store.readEpisode(id: .init(rawValue: id))
        } catch {
            XCTFail("Could not create mapped episode: \(error)")
            return nil
        }
    }

    private func writeCollection(in store: SentryAppHangStore, id: UUID, address: UInt64, createdAt: Date? = nil) throws {
        let backend = try createCollection(in: store, id: id, createdAt: createdAt ?? time)
        try writeSample(to: backend, address: address, parent: .root(threadID: 0))
    }

    private func createCollection(in store: SentryAppHangStore, id: UUID, createdAt: Date) throws -> SentryMmapHangPersistence {
        try .init(
            id: .init(rawValue: id), createdAt: createdAt, sdkVersion: "1.2.3", capacities: .init(images: 1, frames: 1, nodes: 1, stringBytes: 32),
            store: store.collections
        )
    }

    private func writeSample(to backend: SentryMmapHangPersistence, address: UInt64, parent: SentryHangPersistence.Node.Parent) throws {
        let image = try backend.appendImage(.init(path: "/app/Sample", debugUUID: nil, loadAddress: address, size: 1, preferredLoadAddress: nil))
        let frame = try backend.appendFrame(.init(instructionAddress: address, imageID: image))
        let node = try backend.appendNode(.init(parent: parent, frameID: frame))
        try backend.recordSample(endingAt: node)
    }
}
