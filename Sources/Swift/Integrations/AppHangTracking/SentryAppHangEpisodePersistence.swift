import Foundation

enum SentryAppHangEpisodePersistenceError: Error {
    case unsupportedVersion
}

#if DEBUG // Test support.
/// Stores live episode data and exposes persisted episodes for recovery.
///
/// Callers start each recording before requesting a sample writer, serialize checkpoint
/// updates, and release the writer before finalizing. Live recordings are not listed for recovery.
protocol SentryAppHangEpisodePersistence {
    /// Selects storage before sampling starts. Repeated starts for a live ID keep its original writer.
    func startRecording(id: SentryHangPersistence.ID, createdAt: Date)

    /// Gives the sampler the existing writer without creating or changing the episode's storage.
    func recordingBackend(for id: SentryHangPersistence.ID) -> (any SentryHangPersistenceBackend)?

    /// Publishes an observation for restart recovery without waiting for sampling to finish.
    /// Memory-only recordings receive their final observation through `finishRecording` instead.
    func publishEpisode(_ checkpoint: SentryHangPersistence.Episode) throws

    /// Closes a recording after sampling stops and returns its diagnostic, if available.
    /// Pass a nil checkpoint to discard an episode that never became reportable.
    func finishRecording(id: SentryHangPersistence.ID, checkpoint: SentryHangPersistence.Episode?) throws -> SentryAppHangFlameGraph.Payload?

    /// Lists on-disk recovery candidates without exposing collections that writers still use.
    func persistedEpisodeIDs() -> [SentryHangPersistence.ID]

    /// Reads the last published checkpoint without opening the sample tables, so classification
    /// can run independently of diagnostic reconstruction. Returns nil if none was published.
    func readEpisode(id: SentryHangPersistence.ID) throws -> SentryHangPersistence.Episode?

    /// Saves an existing fatal classification so it survives app-state rotation on a later launch.
    /// Returns false if the persisted episode no longer exists.
    func markInferredFatal(id: SentryHangPersistence.ID) throws -> Bool

    /// Drops expired collections or those with unreadable metadata before restoration.
    /// Returns remaining candidates and leaves unsupported formats untouched.
    func pruneCollections(before cutoff: Date) -> [SentryHangPersistence.ID]

    /// Discards an on-disk collection, for example when recovery finds no reportable outcome.
    /// Unlike `complete`, it never removes a memory-only report.
    func removePersistedEpisode(id: SentryHangPersistence.ID)

    /// Bounds the on-disk retry backlog by keeping the newest of the supplied pending episodes.
    func trimPersistedEpisodes(_ episodes: [SentryHangPersistence.Episode])

    /// Lists recovered and inferred-fatal episodes awaiting delivery, including memory-only reports.
    func pendingEpisodes() -> [SentryHangPersistence.Episode]

    /// Loads a pending episode's diagnostic on demand. Returns nil if the samples cannot form
    /// a main-thread flame graph.
    func readDiagnostic(id: SentryHangPersistence.ID) throws -> SentryAppHangFlameGraph.Payload?

    /// Releases the episode's data after the delivery path accepts the report, so reads alone
    /// never remove data needed for retries.
    func complete(id: SentryHangPersistence.ID)
}

extension SentryDefaultAppHangEpisodePersistence: SentryAppHangEpisodePersistence { }
#else
typealias SentryAppHangEpisodePersistence = SentryDefaultAppHangEpisodePersistence
#endif

private typealias SentryAppHangRecordingFinalizer = (
    SentryDefaultAppHangEpisodePersistence, SentryHangPersistence.ID, SentryHangPersistence.Episode?
) throws -> SentryAppHangFlameGraph.Payload?

private protocol SentryAppHangEpisodeRecording: SentryHangPersistenceBackend {
    func publishEpisode(_ checkpoint: SentryHangPersistence.Episode) throws
    func makeFinalizer() -> SentryAppHangRecordingFinalizer
}

/// Selects and owns one storage backend per hang episode.
///
/// Attempts to create a mapped collection for each new episode. If creation fails, that
/// episode stays in memory. A later episode can still use mapped storage. The mapped backend
/// keeps checkpoints alongside stack samples so they can be reopened after process exit.
/// In-memory episodes are only available in the process that recorded them.
///
/// Both backends bound sample storage, and the service limits pending report retention.
/// Mapped writes are not synchronously flushed, so recovery after a reboot or power loss
/// is not guaranteed.
// swiftlint:disable:next type_body_length
final class SentryDefaultAppHangEpisodePersistence {
    private struct MemoryEpisode {
        let checkpoint: SentryHangPersistence.Episode
        let diagnostic: SentryAppHangFlameGraph.Payload
    }

    private struct State {
        var recordings: [SentryHangPersistence.ID: any SentryAppHangEpisodeRecording] = [:]
        // Also excludes mapped collections while their writers are being opened or finalized.
        var liveCollections: Set<SentryHangPersistence.ID> = []
        var memoryEpisodes: [SentryHangPersistence.ID: MemoryEpisode] = [:]
    }

    // The node cap covers the benchmarked sampling workload and stays below the observed
    // jump in heap usage (see PR #9864). Frame and image caps match it to allow one distinct
    // frame per node and one distinct image per frame. The string budget is an arbitrary
    // limit on UTF-8 image paths, not a measured threshold.
    static let defaultCapacities = SentryHangPersistence.Capacities(
        images: 20_000,
        frames: 20_000,
        nodes: 20_000,
        stringBytes: 4 * 1_024 * 1_024
    )

    private static let maximumPendingReports = 5
    private let collections: SentryHangCollectionStore
    private let capacities: SentryHangPersistence.Capacities
    private let state = SentryMutex(State())

    init(collections: SentryHangCollectionStore, capacities: SentryHangPersistence.Capacities = defaultCapacities) {
        self.collections = collections
        self.capacities = capacities
    }

    /// The episode processing queue creates the recording before scheduling sampling.
    func startRecording(id: SentryHangPersistence.ID, createdAt: Date) {
        guard state.withLock({ state in
            state.recordings[id] == nil && state.liveCollections.insert(id).inserted
        }) else { return }

        do {
            let writer = try SentryMmapHangPersistence(
                id: id, createdAt: createdAt, sdkVersion: SentryMeta.versionString, capacities: capacities, store: collections
            )
            state.withLock { $0.recordings[id] = writer }
        } catch {
            SentrySDKLog.error("Unable to create mapped app hang recording \(id). Falling back to memory: \(error)")
            let memory = SentryInMemoryHangPersistence(capacities: capacities)
            state.withLock {
                $0.liveCollections.remove(id)
                $0.recordings[id] = memory
            }
        }
    }

    func recordingBackend(for id: SentryHangPersistence.ID) -> (any SentryHangPersistenceBackend)? {
        state.withLock { $0.recordings[id] }
    }

    func publishEpisode(_ checkpoint: SentryHangPersistence.Episode) throws {
        let id = SentryHangPersistence.ID(rawValue: checkpoint.episode.id)
        let recording = state.withLock { $0.recordings[id] }
        try recording?.publishEpisode(checkpoint)
    }

    /// Call after the sampling queue releases its recorder. A nil checkpoint means the
    /// episode never became reportable. Only recovered episodes are retained for delivery.
    func finishRecording(id: SentryHangPersistence.ID, checkpoint: SentryHangPersistence.Episode?) throws -> SentryAppHangFlameGraph.Payload? {
        guard let finalize = detachRecording(id: id) else { return nil }
        return try finalize(self, id, checkpoint)
    }

    /// Release the service's reference to the writer before invoking its finalizer.
    private func detachRecording(id: SentryHangPersistence.ID) -> SentryAppHangRecordingFinalizer? {
        let recording = state.withLock { $0.recordings.removeValue(forKey: id) }
        return recording?.makeFinalizer()
    }

    func persistedEpisodeIDs() -> [SentryHangPersistence.ID] {
        let ids = collections.listCollectionIDs()
        return state.withLock { state in ids.filter { !state.liveCollections.contains($0) } }
    }

    func readEpisode(id: SentryHangPersistence.ID) throws -> SentryHangPersistence.Episode? {
        do {
            return try SentryMmapHangPersistence.readEpisode(id: id, store: collections)
        } catch SentryHangMappedStorageError.unsupportedVersion {
            throw SentryAppHangEpisodePersistenceError.unsupportedVersion
        }
    }

    func markInferredFatal(id: SentryHangPersistence.ID) throws -> Bool {
        try SentryMmapHangPersistence.markInferredFatal(id: id, store: collections)
    }

    func pruneCollections(before cutoff: Date) -> [SentryHangPersistence.ID] {
        persistedEpisodeIDs().filter { id in
            do {
                guard let createdAt = try SentryMmapHangPersistence.readCreationDate(id: id, store: collections) else { return false }
                if createdAt >= cutoff { return true }
            } catch SentryHangMappedStorageError.unsupportedVersion {
                // A different SDK release may still be able to read this collection.
                return false
            } catch {
                SentrySDKLog.warning("Removing unreadable mapped app hang \(id): \(error)")
            }
            removePersistedEpisode(id: id)
            return false
        }
    }

    func removePersistedEpisode(id: SentryHangPersistence.ID) {
        collections.removeDirectory(for: id)
        state.withLock { _ = $0.liveCollections.remove(id) }
    }

    func trimPersistedEpisodes(_ episodes: [SentryHangPersistence.Episode]) {
        for expired in episodes.sorted(by: { $0.episode.observedAt < $1.episode.observedAt }).dropLast(Self.maximumPendingReports) {
            removePersistedEpisode(id: .init(rawValue: expired.episode.id))
        }
    }

    func pendingEpisodes() -> [SentryHangPersistence.Episode] {
        let memory = state.withLock { $0.memoryEpisodes.values.map(\.checkpoint) }
        return loadPendingPersistedEpisodes() + memory
    }

    func readDiagnostic(id: SentryHangPersistence.ID) throws -> SentryAppHangFlameGraph.Payload? {
        if let diagnostic = state.withLock({ $0.memoryEpisodes[id]?.diagnostic }) {
            return diagnostic
        }
        return try readMappedDiagnostic(id: id)
    }

    func complete(id: SentryHangPersistence.ID) {
        if state.withLock({ $0.memoryEpisodes.removeValue(forKey: id) }) == nil {
            removePersistedEpisode(id: id)
        }
    }

    private func loadPendingPersistedEpisodes() -> [SentryHangPersistence.Episode] {
        persistedEpisodeIDs().compactMap { id in
            do {
                guard let checkpoint = try readEpisode(id: id), checkpoint.isInferredFatal || checkpoint.episode.outcome == .recovered else { return nil }
                return checkpoint
            } catch SentryAppHangEpisodePersistenceError.unsupportedVersion {
                SentrySDKLog.debug("Skipping pending app hang \(id) with an unsupported episode version")
                return nil
            } catch {
                SentrySDKLog.error("Unable to read pending app hang \(id): \(error)")
                return nil
            }
        }
    }

    fileprivate func retainMappedEpisodeForDelivery(id: SentryHangPersistence.ID) {
        state.withLock { _ = $0.liveCollections.remove(id) }
        trimPersistedEpisodes(loadPendingPersistedEpisodes())
    }

    fileprivate func stageMemoryEpisode(_ checkpoint: SentryHangPersistence.Episode, diagnostic: SentryAppHangFlameGraph.Payload, id: SentryHangPersistence.ID) {
        state.withLock { state in
            state.memoryEpisodes[id] = .init(checkpoint: checkpoint, diagnostic: diagnostic)
            if state.memoryEpisodes.count > Self.maximumPendingReports,
               let oldest = state.memoryEpisodes.filter({ $0.key != id }).min(by: { $0.value.checkpoint.episode.observedAt < $1.value.checkpoint.episode.observedAt }) {
                state.memoryEpisodes.removeValue(forKey: oldest.key)
            }
        }
    }

    fileprivate func readMappedDiagnostic(id: SentryHangPersistence.ID) throws -> SentryAppHangFlameGraph.Payload? {
        let view = try SentryMmapHangPersistence.openReadView(id: id, maximumCapacities: capacities, store: collections)
        let images = try (0..<view.imageCount).map(view.image(at:))
        let frames = try (0..<view.frameCount).map(view.frame(at:))
        let nodes = try (0..<view.nodeCount).map(view.node(at:))

        return SentryAppHangFlameGraph.makePayload(
            images: images,
            frames: frames,
            nodes: nodes,
            attributedThreadID: SentryAppHangFlameGraph.mainThreadID
        )
    }
}

extension SentryMmapHangPersistence: SentryAppHangEpisodeRecording {
    fileprivate func makeFinalizer() -> SentryAppHangRecordingFinalizer {
        // Reopening a collection must not keep its mapped writer alive.
        { persistence, id, checkpoint in
            guard let checkpoint else {
                persistence.removePersistedEpisode(id: id)
                return nil
            }
            defer {
                if checkpoint.episode.outcome == .recovered {
                    persistence.retainMappedEpisodeForDelivery(id: id)
                } else {
                    persistence.removePersistedEpisode(id: id)
                }
            }
            return try persistence.readMappedDiagnostic(id: id)
        }
    }
}

extension SentryInMemoryHangPersistence: SentryAppHangEpisodeRecording {
    fileprivate func publishEpisode(_: SentryHangPersistence.Episode) {
        // Memory-only recordings receive the last observation at finalization.
    }

    fileprivate func makeFinalizer() -> SentryAppHangRecordingFinalizer {
        { [self] persistence, id, checkpoint in
            guard let checkpoint else { return nil }
            let diagnostic = SentryAppHangFlameGraph.makePayload(
                images: images, frames: frames, nodes: nodes,
                attributedThreadID: SentryAppHangFlameGraph.mainThreadID
            )
            if checkpoint.episode.outcome == .recovered, let diagnostic {
                persistence.stageMemoryEpisode(checkpoint, diagnostic: diagnostic, id: id)
            }
            return diagnostic
        }
    }
}
