#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
@_spi(Private) @testable import SentryTestUtils
import _SentryPrivate
import XCTest

final class SentryAppHangReporterTests: XCTestCase {
    private var files: SentryFileManager!
    private let currentRun = SentryCurrentRun()

    override func setUpWithError() throws {
        try super.setUpWithError()
        let options = Options()
        options.dsn = "https://test@example.invalid/1"
        options.cacheDirectoryPath = NSTemporaryDirectory().appending(UUID().uuidString)
        files = try SentryFileManager(options: options, dateProvider: TestCurrentDateProvider(), dispatchQueueWrapper: TestSentryDispatchQueueWrapper())
    }

    override func tearDown() {
        files?.deleteAllFolders()
        super.tearDown()
    }

    func testSubmit_whenDiagnosticIsUsable_shouldReportOutcomeWithOriginalContextAndNoCompetingStack() throws {
        for fatal in [false, true] {
            // -- Arrange --
            let sink = TestEventSourceSink()
            let record = makeRecord(fatal: fatal)
            let reporter = try makeReporter(sink: sink, files: files, previousRun: record.episode.runId)
            let graph = try flamegraph()

            // -- Act --
            let result = reporter.submit(record, diagnostic: graph, session: nil)

            // -- Assert --
            XCTAssertEqual(result, .accepted)
            let report = try XCTUnwrap(sink.submittedReports.first)
            XCTAssertEqual(report.source, .appHangV3)
            XCTAssertEqual(report.runId, record.episode.runId)
            XCTAssertEqual(report.event.releaseName, "original@1")
            XCTAssertEqual(report.event.dist, "7")
            XCTAssertEqual(report.event.tags, ["run": "original"])
            XCTAssertEqual(report.event.context?["replay"]?["replay_id"] as? String, "0123456789abcdef0123456789abcdef")
            XCTAssertEqual(report.event.level, fatal ? .fatal : .error)
            let exception = try XCTUnwrap(report.event.exceptions?.first)
            XCTAssertEqual(exception.type, fatal ? "FatalAppHang" : "NonFatalAppHang")
            XCTAssertNil(exception.stacktrace)
            XCTAssertEqual(exception.mechanism?.type, "AppHangV3")
            XCTAssertEqual(exception.mechanism?.synthetic?.boolValue, true)
            XCTAssertEqual(exception.mechanism?.handled?.boolValue, !fatal)
            XCTAssertEqual(report.event.timestamp, record.observedAt)
            guard case .appHang(let hint?, _) = report.kind else { return XCTFail("Expected a hang with a flamegraph") }
            let attachment = try XCTUnwrap(hint.attachments.first)
            XCTAssertEqual(attachment.filename, "flamegraph.json")
            XCTAssertEqual(attachment.contentType, "application/json")
            XCTAssertEqual(attachment.attachmentType, .flamegraph)
            XCTAssertEqual(attachment.data, graph)
        }
    }

    func testSubmit_whenRecoveryWasObservedAfterBackgrounding_shouldKeepTimestampsSeparateFromDuration() throws {
        // -- Arrange --
        let sink = TestEventSourceSink()
        let reporter = SentryAppHangReporter(sink: sink, fileManager: files, currentRunId: currentRun.id)
        let record = makeRecord(fatal: false, backgrounded: true)

        // -- Act --
        _ = reporter.submit(record, diagnostic: try flamegraph(), session: nil)

        // -- Assert --
        let event = try XCTUnwrap(sink.submittedReports.first?.event)
        XCTAssertNil(event.exceptions?.first?.mechanism?.data?["app_hang_duration"])
        XCTAssertEqual(event.context?["app_hang"] as? [String: Double], [
            "duration": 2, "run_loop_iteration_started_at": 98, "profiling_started_at": 98.25, "profiling_ended_at": 99.75,
            "foreground_observation_ended_at": 100, "backgrounded_at": 101, "hang_recovery_observed_at": 160
        ])
    }

    func testSubmit_whenDiagnosticIsMissingOrInvalid_shouldNotSubmitAnEvent() {
        // -- Arrange --
        let sink = TestEventSourceSink()
        let reporter = SentryAppHangReporter(sink: sink, fileManager: files, currentRunId: currentRun.id)
        let record = makeRecord(fatal: false)

        // -- Act and assert --
        XCTAssertEqual(reporter.submit(record, diagnostic: nil, session: nil), .accepted)
        XCTAssertEqual(reporter.submit(record, diagnostic: Data("{}".utf8), session: nil), .accepted)
        XCTAssertTrue(sink.submittedReports.isEmpty)
    }

    @available(*, deprecated, message: "Tests beforeSendWithHint compatibility")
    func testSubmit_whenGlobalFilterDropsHang_shouldKeepAbnormalSession() throws {
        for (hasDiagnostic, dropEvent) in [(true, false), (true, true), (false, false)] {
            // -- Arrange --
            let options = Options()
            options.dsn = "https://test@example.invalid/1"
            options.cacheDirectoryPath = NSTemporaryDirectory().appending(UUID().uuidString)
            options.dist = "current-dist"
            let fixture = try CaptureFixture(options: options)
            defer { fixture.files.deleteAllFolders() }
            let calls = Invocations<Hint>()
            options.beforeSendWithHint = { event, hint in
                calls.record(hint)
                XCTAssertEqual(hint.attachments.map(\.filename), ["flamegraph.json"])
                XCTAssertEqual(event.dist, "7")
                XCTAssertNil(event.threads)
                guard !dropEvent else { return nil }
                hint.attachments.append(Attachment(data: Data("details".utf8), filename: "details.txt"))
                return event
            }
            let record = makeRecord(fatal: true)
            let reporter = try makeReporter(sink: fixture.sink, files: fixture.files, previousRun: record.episode.runId)
            let session = SentrySession(releaseName: "original@1", distinctId: "user")
            session.endAbnormal(withTimestamp: Date())
            session.abnormalMechanism = "anr_foreground"
            let graph = try flamegraph()

            // -- Act --
            XCTAssertEqual(reporter.submit(record, diagnostic: hasDiagnostic ? graph : nil, session: session), .accepted)

            // -- Assert --
            XCTAssertEqual(calls.invocations.count, hasDiagnostic ? 1 : 0)
            let cached = try XCTUnwrap(fixture.files.getNextEnvelope())
            let envelope = try XCTUnwrap(SentrySerializationSwift.envelope(with: cached.contents))
            let includesEvent = hasDiagnostic && !dropEvent
            XCTAssertEqual(envelope.items.map(\.header.type), includesEvent ? ["event", "attachment", "attachment", "session"] : ["session"])
            let sessionItem = try XCTUnwrap(envelope.items.last)
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(sessionItem.data)) as? [String: Any])
            XCTAssertEqual(body["status"] as? String, "abnormal")
            XCTAssertEqual(body["abnormal_mechanism"] as? String, "anr_foreground")
            if includesEvent {
                XCTAssertEqual(envelope.header.eventId, SentryId(uuid: record.id))
                XCTAssertEqual(envelope.items.element(at: 1)?.data, graph)
            }
        }
    }

    func testCapturePending_whenEnvelopeIsQueuedWithoutNetwork_shouldRemoveRawCollection() throws {
        // -- Arrange --
        let options = Options()
        options.dsn = "https://test@example.invalid/1"
        options.cacheDirectoryPath = NSTemporaryDirectory().appending(UUID().uuidString)
        let fixture = try CaptureFixture(options: options)
        defer { fixture.files.deleteAllFolders() }
        let run = SentryCurrentRun()
        let collections = SentryDefaultHangCollectionStore(fileManager: fixture.files)
        let persistence = SentryDefaultAppHangEpisodePersistence(collections: collections)
        let record = makeRecord(fatal: false, runId: run.id)
        let episode = record.episode.episode
        let id = SentryHangPersistence.ID(rawValue: episode.id)
        persistence.startRecording(id: id, createdAt: episode.observedAt)
        do {
            let samples = try XCTUnwrap(persistence.recordingBackend(for: id))
            let frame = try samples.appendFrame(.init(instructionAddress: 0x1000, imageID: nil))
            let node = try samples.appendNode(.init(parent: .root(threadID: 0), frameID: frame))
            try samples.recordSample(endingAt: node)
        }
        try persistence.publishEpisode(record.episode)
        persistence.finishRecording(id: id, checkpoint: record.episode)
        let relaunched = SentryAppHangStore(
            fileManager: fixture.files, runId: currentRun.id, crashReporterState: TestSentryCrashReporterState(),
            reportQueue: TestSentryDispatchQueueWrapper(), persistence: SentryDefaultAppHangEpisodePersistence(collections: collections)
        )

        // -- Act --
        SentryAppHangReporter(sink: fixture.sink, fileManager: fixture.files, currentRunId: currentRun.id).capturePending(from: relaunched) { true }

        // -- Assert --
        XCTAssertNil(collections.existingDirectory(for: id))
        let cached = try XCTUnwrap(fixture.files.getNextEnvelope())
        let envelope = try XCTUnwrap(SentrySerializationSwift.envelope(with: cached.contents))
        XCTAssertEqual(envelope.header.eventId, SentryId(uuid: episode.id))
        XCTAssertEqual(envelope.items.map(\.header.type), ["event", "attachment"])
    }

    private struct HubProvider: CurrentHubProvider {
        let currentHub: SentryHubInternal
    }

    private final class DiskTransport: TestTransport {
        let fileManager: SentryFileManager

        init(fileManager: SentryFileManager) {
            self.fileManager = fileManager
        }

        @objc func enqueueDurably(_ envelope: SentryEnvelope) -> Bool {
            fileManager.store(envelope) != nil
        }
    }

    private struct CaptureFixture {
        let files: SentryFileManager
        let sink: SentryHubEventSourceSink

        init(options: Options) throws {
            let date = TestCurrentDateProvider()
            let queue = TestSentryDispatchQueueWrapper()
            files = try SentryFileManager(options: options, dateProvider: date, dispatchQueueWrapper: queue)
            let dependencies = SentryDependencyContainer.sharedInstance()
            let client = SentryClientInternal(options: options, dateProvider: date,
                                              transportAdapter: SentryTransportAdapter(transports: [DiskTransport(fileManager: files)], options: options),
                                              fileManager: files, threadInspector: dependencies.threadInspector, debugImageProvider: dependencies.debugImageProvider,
                                              random: dependencies.random, locale: .current, timezone: .current, eventContextEnricher: dependencies.eventContextEnricher,
                                              binaryImageCache: dependencies.binaryImageCache, dispatchQueueWrapper: queue)
            let hub = SentryHubInternal(client: client, andScope: Scope())
            sink = SentryHubEventSourceSink(dependencies: HubProvider(currentHub: hub))
        }
    }

    private func makeReporter(sink: SentryEventSourceSink, files: SentryFileManager, previousRun: SentryCurrentRun.ID) throws -> SentryAppHangReporter {
        let scope = try XCTUnwrap(SentryScopePersistentStore(fileManager: files, dispatchQueueWrapper: TestSentryDispatchQueueWrapper()))
        scope.writeDistToDisk(dist: "7")
        scope.writeTagsToDisk(tags: ["run": "original"])
        scope.writeContextToDisk(context: ["replay": ["replay_id": "0123456789abcdef0123456789abcdef"]])
        scope.moveAllCurrentStateToPreviousState()
        files.store(SentryAppState(releaseName: "original@1", osVersion: "1", vendorId: "sample-vendor", isDebugging: false,
                                   systemBootTimestamp: Date(timeIntervalSince1970: 1), runId: previousRun))
        files.moveAppStateToPreviousAppState()
        return SentryAppHangReporter(sink: sink, fileManager: files, currentRunId: currentRun.id, scopeStore: scope)
    }

    private func makeRecord(fatal: Bool, backgrounded: Bool = false, runId: SentryCurrentRun.ID = SentryCurrentRun().id) -> SentryAppHangReport {
        let episode = SentryAppHangEpisode(id: UUID(), startedAt: Date(timeIntervalSince1970: 98), observedAt: Date(timeIntervalSince1970: backgrounded ? 160 : 100),
                                           foregroundObservationEndedAt: fatal ? nil : Date(timeIntervalSince1970: 100),
                                           backgroundedAt: backgrounded ? Date(timeIntervalSince1970: 101) : nil,
                                           duration: .seconds(2), outcome: fatal ? .ongoing : .recovered)
        let checkpoint = SentryHangPersistence.Episode(episode: episode, runId: runId, crashHandlerEnabled: true,
                                                       profilingStartedAt: Date(timeIntervalSince1970: 98.25), profilingEndedAt: Date(timeIntervalSince1970: 99.75))
        return SentryAppHangReport(episode: checkpoint, isFatal: fatal)
    }

    private func flamegraph() throws -> Data {
        let payload = SentryRelayWireFormat.Attachments.FlameGraph(
            frames: [.init(instructionAddress: "0x1000", package: nil, inApp: nil)],
            nodes: [.init(frameID: .init(0), sampleCount: 1, children: nil)],
            trees: [.init(roots: [.init(0)], threadAttributed: true)],
            debugMeta: .init(images: [])
        )
        return try JSONEncoder().encode(payload)
    }
}
