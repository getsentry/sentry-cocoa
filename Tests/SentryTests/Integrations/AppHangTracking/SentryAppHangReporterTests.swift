#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
@_spi(Private) @testable import SentryTestUtils
import _SentryPrivate
import XCTest

final class SentryAppHangReporterTests: XCTestCase {
    func testSubmit_whenDiagnosticIsUsable_shouldReportOutcomeWithOriginalContextAndNoCompetingStack() throws {
        for fatal in [false, true] {
            // -- Arrange --
            let sink = TestEventSourceSink()
            let reporter = SentryAppHangReporter(sink: sink, beforeSend: nil)
            let record = makeRecord(fatal: fatal)
            let graph = try flamegraph()

            // -- Act --
            let result = reporter.submit(record, diagnostic: graph, session: nil)

            // -- Assert --
            XCTAssertEqual(result, .accepted)
            let report = try XCTUnwrap(sink.submittedReports.first)
            XCTAssertEqual(report.source, .appHangV3)
            XCTAssertEqual(report.runId, record.runId)
            XCTAssertEqual(report.event.releaseName, "original@1")
            XCTAssertEqual(report.event.dist, "7")
            XCTAssertEqual(report.event.tags, ["run": "original"])
            XCTAssertEqual(report.event.context?["replay"]?["replay_id"] as? String, "0123456789abcdef0123456789abcdef")
            XCTAssertEqual(report.event.level, fatal ? .fatal : .error)
            let exception = try XCTUnwrap(report.event.exceptions?.first)
            XCTAssertNil(exception.stacktrace)
            XCTAssertEqual(exception.mechanism?.handled?.boolValue, !fatal)
            XCTAssertEqual(report.event.timestamp, record.updatedAt)
            guard case .appHang(let hint?, _, _) = report.kind else { return XCTFail("Expected a hang with a flamegraph") }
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
        let reporter = SentryAppHangReporter(sink: sink, beforeSend: nil)
        var record = makeRecord(fatal: false)
        record.updatedAt = Date(timeIntervalSince1970: 160)
        record.timing = .init(profilingStartedAt: Date(timeIntervalSince1970: 98.25), profilingEndedAt: Date(timeIntervalSince1970: 99.75),
                              foregroundObservationEndedAt: Date(timeIntervalSince1970: 100), backgroundedAt: Date(timeIntervalSince1970: 101),
                              recoveryObservedAt: record.updatedAt)

        // -- Act --
        _ = reporter.submit(record, diagnostic: try flamegraph(), session: nil)

        // -- Assert --
        let event = try XCTUnwrap(sink.submittedReports.first?.event)
        XCTAssertEqual(event.exceptions?.first?.mechanism?.data?["app_hang_duration"] as? Double, 2)
        XCTAssertEqual(event.context?["app_hang"] as? [String: Double], [
            "run_loop_iteration_started_at": 98, "profiling_started_at": 98.25, "profiling_ended_at": 99.75,
            "foreground_observation_ended_at": 100, "backgrounded_at": 101, "hang_recovery_observed_at": 160
        ])
    }

    func testSubmit_whenDiagnosticIsMissingOrInvalid_shouldNotSubmitAnEvent() {
        // -- Arrange --
        let sink = TestEventSourceSink()
        let reporter = SentryAppHangReporter(sink: sink, beforeSend: nil)
        let record = makeRecord(fatal: false)

        // -- Act and assert --
        XCTAssertEqual(reporter.submit(record, diagnostic: nil, session: nil), .accepted)
        XCTAssertEqual(reporter.submit(record, diagnostic: Data("{}".utf8), session: nil), .accepted)
        XCTAssertTrue(sink.submittedReports.isEmpty)
    }

    @available(*, deprecated, message: "Tests beforeSendWithHint compatibility")
    func testSubmit_whenCallbacksFilterHang_shouldKeepAbnormalSessionAndRunCallbacksInOrder() throws {
        for dropAt in ["neither", "hang", "global", "missing diagnostic"] {
            // -- Arrange --
            let options = Options()
            options.dsn = "https://test@example.invalid/1"
            options.cacheDirectoryPath = NSTemporaryDirectory().appending(UUID().uuidString)
            options.dist = "current-dist"
            let fixture = try CaptureFixture(options: options)
            defer { fixture.files.deleteAllFolders() }
            let calls = Invocations<String>()
            let callbackHint = Invocations<Hint>()
            options.beforeSendWithHint = { event, hint in
                calls.record("global")
                XCTAssertIdentical(hint, callbackHint.first)
                XCTAssertEqual(hint.attachments.map(\.filename), ["flamegraph.json", "details.txt"])
                XCTAssertEqual(event.tags?["replacement"], "yes")
                XCTAssertEqual(event.dist, "7")
                XCTAssertNil(event.threads)
                return dropAt == "global" ? nil : event
            }
            let reporter = SentryAppHangReporter(sink: fixture.sink) { event, hint in
                calls.record("hang")
                callbackHint.record(hint)
                XCTAssertEqual(hint.attachments.first?.filename, "flamegraph.json")
                guard dropAt != "hang" else { return nil }
                hint.attachments.append(Attachment(data: Data("details".utf8), filename: "details.txt"))
                let replacement = Event(level: event.level)
                replacement.tags = ["replacement": "yes"]
                replacement.dist = event.dist
                replacement.releaseName = event.releaseName
                replacement.exceptions = event.exceptions
                return replacement
            }
            let record = makeRecord(fatal: true)
            let session = SentrySession(releaseName: "original@1", distinctId: "user")
            session.endAbnormal(withTimestamp: Date())
            session.abnormalMechanism = "anr_foreground"
            let graph = try flamegraph()

            // -- Act --
            XCTAssertEqual(reporter.submit(record, diagnostic: dropAt == "missing diagnostic" ? nil : graph, session: session), .accepted)

            // -- Assert --
            let expectedCalls = dropAt == "missing diagnostic" ? [] : (dropAt == "hang" ? ["hang"] : ["hang", "global"])
            XCTAssertEqual(calls.invocations, expectedCalls)
            let cached = try XCTUnwrap(fixture.files.getOldestEnvelope())
            let envelope = try XCTUnwrap(SentrySerializationSwift.envelope(with: cached.contents))
            XCTAssertEqual(envelope.items.map(\.header.type), dropAt == "neither" ? ["event", "attachment", "attachment", "session"] : ["session"])
            let sessionItem = try XCTUnwrap(envelope.items.last)
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(sessionItem.data)) as? [String: Any])
            XCTAssertEqual(body["status"] as? String, "abnormal")
            XCTAssertEqual(body["abnormal_mechanism"] as? String, "anr_foreground")
            if dropAt == "neither" {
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
        let store = SentryAppHangStore(fileManager: fixture.files, runId: run.id)
        let episode = SentryAppHangEpisode(duration: .seconds(2), isSamplingEligible: true, isReportingEligible: true, outcome: .recovered)
        let now = Date()
        let id = SentryHangPersistence.ID(rawValue: episode.id)
        let samples = try store.startCollection(id: id, createdAt: now)
        let frame = try samples.appendFrame(.init(instructionAddress: 0x1000, imageID: nil))
        let node = try samples.appendNode(.init(parent: .root(threadID: 0), frameID: frame))
        try samples.recordSample(endingAt: node)
        let record = try XCTUnwrap(store.record(episode, observedAt: now, startedAt: now.addingTimeInterval(-2), timing: .init(), mapped: samples.episode) {
            .init(release: "original@1", environment: nil, dist: nil, scope: nil, crashHandlerEnabled: true)
        })
        store.stageRecovery(record, mapped: true, memoryDiagnostic: nil)

        // -- Act --
        SentryAppHangReporter(sink: fixture.sink, beforeSend: nil).capturePending(from: store) { true }

        // -- Assert --
        XCTAssertNil(store.collections.existingDirectory(for: id))
        let cached = try XCTUnwrap(fixture.files.getOldestEnvelope())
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

    private func makeRecord(fatal: Bool) -> SentryAppHangRecord {
        let episode = SentryAppHangEpisode(duration: .seconds(2), isSamplingEligible: true, isReportingEligible: true, outcome: fatal ? .ongoing : .recovered)
        return SentryAppHangRecord(episode: episode, runId: SentryCurrentRun().id, observedAt: Date(timeIntervalSince1970: 100),
                                   state: fatal ? .fatal : .recovered,
                                   context: .init(release: "original@1", environment: "production", dist: "7",
                                                  scope: Data("{\"tags\":{\"run\":\"original\"},\"replay_id\":\"0123456789abcdef0123456789abcdef\"}".utf8), crashHandlerEnabled: true))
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
