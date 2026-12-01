#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
@_spi(Private) import SentryTestUtils
import XCTest

final class SentryAppHangStoreTests: XCTestCase {
    private var fileManager: SentryFileManager!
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
        fileManager?.deleteAllFolders()
        super.tearDown()
    }

    func testClassifyPreviousRun_whenUnresolvedAndActive_shouldPreserveOriginalEvidenceAcrossWrites() throws {
        // -- Arrange --
        let original = makeStore(run: oldRun)
        let previous = appState(run: oldRun)
        XCTAssertNotNil(record(.ongoing, in: original))
        try writeCollection(in: original, id: episodeId, address: 0x1234)
        fileManager.store(previous)
        fileManager.moveAppStateToPreviousAppState()
        let relaunched = makeStore(run: newRun)
        let current = appState(run: newRun)

        // -- Act --
        let fatal = try XCTUnwrap(relaunched.classifyPreviousRun(currentAppState: current, crashedLastLaunch: false))
        let nextID = UUID()
        XCTAssertNotNil(record(.ongoing, in: relaunched, id: nextID))
        try writeCollection(in: relaunched, id: nextID, address: 0x4567)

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
            XCTAssertNotNil(record(.ongoing, in: original))
            fileManager.store(appState(run: oldRun))
            fileManager.moveAppStateToPreviousAppState()

            // -- Act --
            let resolved = record(outcome, in: original)
            let fatal = makeStore(run: newRun).classifyPreviousRun(currentAppState: appState(run: newRun), crashedLastLaunch: false)

            // -- Assert --
            XCTAssertEqual(resolved?.state, outcome == .recovered ? .recovered : .interrupted)
            XCTAssertNil(fatal)
        }
    }

    func testClassifyPreviousRun_whenLifecycleEvidenceIsInsufficient_shouldNotInferFatality() {
        for reason in ["inactive", "SDK closed", "terminated", "debugger", "reboot", "crashed", "missing", "unrelated"] {
            // -- Arrange --
            let previous = appState(run: reason == "unrelated" ? SentryCurrentRun() : oldRun, debugging: reason == "debugger")
            if reason == "inactive" { previous.isActive = false }
            if reason == "SDK closed" { previous.isSDKRunning = false }
            if reason == "terminated" { previous.wasTerminated = true }
            if reason != "missing" { fileManager.store(previous) }
            fileManager.moveAppStateToPreviousAppState()
            XCTAssertNotNil(record(.ongoing, in: makeStore(run: oldRun)))
            let current = appState(run: newRun, boot: reason == "reboot" ? time : boot)

            // -- Act --
            let fatal = makeStore(run: newRun).classifyPreviousRun(currentAppState: current, crashedLastLaunch: reason == "crashed")

            // -- Assert --
            XCTAssertNil(fatal, reason)
        }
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
        XCTAssertNotNil(record(.ongoing, in: original))
        try writeCollection(in: original, id: episodeId, address: 0x1000)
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
            XCTAssertNotNil(record(.ongoing, in: makeStore(run: oldRun)))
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

    func testReadDiagnostic_whenMappedTreeIsInvalid_shouldDropTheDiagnosticNotTheOutcome() throws {
        // -- Arrange --
        let store = makeStore(run: oldRun)
        XCTAssertNotNil(record(.ongoing, in: store))
        try writeCollection(in: store, id: episodeId, address: 0x1234, parent: .node(.init(rawValue: 0)))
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
        let episode = SentryAppHangEpisode(id: episodeId, duration: .seconds(2), isSamplingEligible: true, isReportingEligible: true, outcome: .ongoing)

        // -- Act --
        store.updateObservation(of: episode, firstObservedAt: time, observedAt: time.addingTimeInterval(3)) { [self] in context }

        // -- Assert --
        let updated = try PropertyListDecoder().decode(SentryAppHangRecord.self, from: fileManager.readData(fromPath: store.recordPath))
        XCTAssertEqual(updated.duration, 5)
        XCTAssertEqual(updated.updatedAt, time.addingTimeInterval(3))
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

    func testClassifyPreviousRun_whenEvidenceIsCorrupt_shouldNotInferFatality() {
        // -- Arrange --
        let store = makeStore(run: oldRun)
        XCTAssertNotNil(record(.ongoing, in: store))
        XCTAssertTrue(fileManager.write(Data("invalid metadata".utf8), toPath: store.recordPath))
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

    private func record(_ outcome: SentryAppHangEpisode.Outcome, in store: SentryAppHangStore, id: UUID? = nil) -> SentryAppHangRecord? {
        store.record(.init(id: id ?? episodeId, duration: .seconds(2), isSamplingEligible: true, isReportingEligible: true, outcome: outcome), observedAt: time) { [self] in context }
    }

    private func writeCollection(in store: SentryAppHangStore, id: UUID, address: UInt64, createdAt: Date? = nil,
                                 parent: SentryHangPersistence.Node.Parent = .root(threadID: 0)) throws {
        let backend = try SentryMmapHangPersistence(
            id: .init(rawValue: id), createdAt: createdAt ?? time, sdkVersion: "1.2.3",
            capacities: .init(images: 1, frames: 1, nodes: 1, stringBytes: 32), store: store.collections
        )
        let image = try backend.appendImage(.init(path: "/app/Sample", debugUUID: nil, loadAddress: address, size: 1, preferredLoadAddress: nil))
        let frame = try backend.appendFrame(.init(instructionAddress: address, imageID: image))
        let node = try backend.appendNode(.init(parent: parent, frameID: frame))
        try backend.recordSample(endingAt: node)
    }
}
