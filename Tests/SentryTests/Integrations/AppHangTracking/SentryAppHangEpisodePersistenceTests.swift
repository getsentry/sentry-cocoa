#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import XCTest

final class SentryAppHangEpisodePersistenceTests: XCTestCase {
    private typealias Records = SentryHangPersistence
    private let time = Date(timeIntervalSince1970: 2_000)
    private let run = SentryCurrentRun()
    private let capacities = Records.Capacities(images: 1, frames: 1, nodes: 1, stringBytes: 32)

    func testStartRecording_whenCalledTwice_shouldKeepTheOriginalSamples() throws {
        // -- Arrange --
        let collections = try makeMappedTestHangStore()
        let persistence = SentryDefaultAppHangEpisodePersistence(collections: collections, capacities: capacities)
        let id = Records.ID(rawValue: UUID())
        persistence.startRecording(id: id, createdAt: time)
        try recordSample(in: persistence, id: id)

        // -- Act --
        persistence.startRecording(id: id, createdAt: time.addingTimeInterval(10))
        let checkpoint = recoveredEpisode(id: id)
        try persistence.publishEpisode(checkpoint)
        persistence.finishRecording(id: id, checkpoint: checkpoint)

        // -- Assert --
        let graph = try XCTUnwrap(persistence.readDiagnostic(id: id))
        XCTAssertEqual(graph.frames.map(\.instructionAddress), ["0x1234"])
        XCTAssertEqual(graph.nodes.map(\.sampleCount), [1])
        XCTAssertNil(persistence.recordingBackend(for: id))
        let relaunched = SentryDefaultAppHangEpisodePersistence(collections: collections, capacities: capacities)
        XCTAssertEqual(try relaunched.readEpisode(id: id)?.episode.outcome, .recovered)
        XCTAssertEqual(try relaunched.readDiagnostic(id: id)?.frames.map(\.instructionAddress), ["0x1234"])
        let view = try SentryMmapHangPersistence.openReadView(id: id, maximumCapacities: capacities, store: collections)
        XCTAssertEqual(view.createdAt, time)
    }

    func testFinishRecording_whenMapped_shouldReleaseTheWriterBeforeReopeningTheCollection() throws {
        // -- Arrange --
        let collections = ObservingHangCollectionStore(store: try makeMappedTestHangStore())
        let persistence = SentryDefaultAppHangEpisodePersistence(collections: collections, capacities: capacities)
        let id = Records.ID(rawValue: UUID())
        persistence.startRecording(id: id, createdAt: time)
        try recordSample(in: persistence, id: id)
        let checkpoint = recoveredEpisode(id: id)
        try persistence.publishEpisode(checkpoint)
        XCTAssertNotNil(persistence.recordingBackend(for: id))
        var reopened = false
        collections.onLookup = { [weak writer = persistence.recordingBackend(for: id)] in
            reopened = true
            XCTAssertNil(writer)
        }

        // -- Act --
        persistence.finishRecording(id: id, checkpoint: checkpoint)
        reopened = false
        let diagnostic = try persistence.readDiagnostic(id: id)

        // -- Assert --
        XCTAssertTrue(reopened)
        XCTAssertEqual(diagnostic?.nodes.map(\.sampleCount), [1])
    }

    func testFinishRecording_whenOneEpisodeCannotMap_shouldKeepOnlyThatEpisodeInMemory() throws {
        // -- Arrange --
        let collections = try makeMappedTestHangStore()
        let persistence = SentryDefaultAppHangEpisodePersistence(collections: collections, capacities: capacities)
        let mapped = Records.ID(rawValue: UUID())
        let fallback = Records.ID(rawValue: UUID())
        let existingDirectory = try collections.createDirectory(for: fallback)

        // -- Act --
        for id in [fallback, mapped] {
            persistence.startRecording(id: id, createdAt: time)
            try recordSample(in: persistence, id: id)
            let checkpoint = recoveredEpisode(id: id)
            try persistence.publishEpisode(checkpoint)
            persistence.finishRecording(id: id, checkpoint: checkpoint)
            XCTAssertEqual(try persistence.readDiagnostic(id: id)?.nodes.map(\.sampleCount), [1])
        }

        // -- Assert --
        XCTAssertEqual(Set(persistence.pendingEpisodes().map(\.episode.id)), [mapped.rawValue, fallback.rawValue])
        XCTAssertEqual(try persistence.readDiagnostic(id: fallback)?.frames.map(\.instructionAddress), ["0x1234"])
        let relaunched = SentryDefaultAppHangEpisodePersistence(collections: collections, capacities: capacities)
        XCTAssertNil(try relaunched.readEpisode(id: fallback))
        XCTAssertEqual(relaunched.pendingEpisodes().map(\.episode.id), [mapped.rawValue])
        persistence.complete(id: fallback)
        XCTAssertEqual(persistence.pendingEpisodes().map(\.episode.id), [mapped.rawValue])
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: existingDirectory.path).isEmpty)
    }

    func testFinishRecording_whenEpisodeNeverBecomesReportable_shouldDiscardTheCollection() throws {
        // -- Arrange --
        let collections = try makeMappedTestHangStore()
        let persistence = SentryDefaultAppHangEpisodePersistence(collections: collections, capacities: capacities)
        let id = Records.ID(rawValue: UUID())
        persistence.startRecording(id: id, createdAt: time)
        try recordSample(in: persistence, id: id)
        XCTAssertNotNil(collections.existingDirectory(for: id))
        XCTAssertFalse(persistence.persistedEpisodeIDs().contains(id))

        // -- Act --
        persistence.finishRecording(id: id, checkpoint: nil)

        // -- Assert --
        XCTAssertNil(persistence.recordingBackend(for: id))
        XCTAssertNil(collections.existingDirectory(for: id))
        XCTAssertTrue(persistence.pendingEpisodes().isEmpty)
    }

    private func recoveredEpisode(id: Records.ID) -> Records.Episode {
        let episode = SentryAppHangEpisode(
            id: id.rawValue, startedAt: time.addingTimeInterval(-2), observedAt: time,
            foregroundObservationEndedAt: time, backgroundedAt: nil, duration: .seconds(2), outcome: .recovered
        )
        return .init(episode: episode, runId: run.id, crashHandlerEnabled: true, profilingStartedAt: nil, profilingEndedAt: nil)
    }

    private func recordSample(in persistence: SentryDefaultAppHangEpisodePersistence, id: Records.ID) throws {
        let writer = try XCTUnwrap(persistence.recordingBackend(for: id))
        let recorder = SentryHangStackRecorder(backend: writer)
        try recorder.recordStack([.init(instructionAddress: 0x1234, image: nil)], forThread: SentryAppHangFlameGraph.mainThreadID)
    }

    private final class ObservingHangCollectionStore: SentryHangCollectionStore {
        let store: SentryDefaultHangCollectionStore
        var onLookup: (() -> Void)?

        init(store: SentryDefaultHangCollectionStore) {
            self.store = store
        }

        func createDirectory(for collectionID: Records.ID) throws -> URL {
            try store.createDirectory(for: collectionID)
        }

        func existingDirectory(for collectionID: Records.ID) -> URL? {
            onLookup?()
            return store.existingDirectory(for: collectionID)
        }

        func listCollectionIDs() -> [Records.ID] {
            store.listCollectionIDs()
        }

        func removeDirectory(for collectionID: Records.ID) {
            store.removeDirectory(for: collectionID)
        }
    }
}
