internal import _SentryPrivate
import Foundation

typealias SentryAppHangProfilerDependencies = ThreadInspectorProvider & DebugImageProvider & DateProviderProvider

/// Collects one profile at a time for an active V3 subscription. Capture and aggregation run
/// on the sampling queue, never in the run-loop observer or on main.
final class SentryAppHangProfiler {
    private typealias Records = SentryHangPersistence
    private static let mainThreadID = SentryAppHangFlameGraph.mainThreadID

    enum Failure: Error {
        case missingMainThread
        case persistence(Error)
    }

    typealias Diagnostic = Result<SentryAppHangFlameGraph.Payload, Failure>
    typealias Completion = (SentryAppHangEpisode, Diagnostic) -> Void

    struct Persistence {
        let store: SentryAppHangStore
        let queue: SentryDispatchQueueWrapper
        let context: () -> SentryAppHangRecord.Context
    }

    private enum RecordedSamples {
        case mapped(Records.ID)
        case memory(SentryInMemoryHangPersistence)
    }

    private struct Observation {
        static let writeInterval: TimeInterval = 1

        let episode: SentryAppHangEpisode
        let firstObservedAt: Date
        var lastWriteUptime: TimeInterval
    }

    private let interval: TimeInterval
    private let maxDuration: TimeInterval
    private let inspector: SentryThreadInspector
    private let imageProvider: SentryDebugImageProvider
    private let dateProvider: SentryCurrentDateProvider
    private let queue: SentryDispatchQueueWrapper
    private let onFinished: Completion
    private let persistence: Persistence?

    private struct SamplingState {
        var generation: UInt = 0
        var isStopped = false
    }

    private let sampling = SentryMutex(SamplingState())

    // Accessed only from the sampling queue. Keep the recording after sampling stops so a later
    // reporting-threshold update can't start a second profile for the same hang.
    private var recording: (samples: RecordedSamples, recorder: SentryHangStackRecorder)?
    private var inApp: [Records.Image: Bool] = [:]
    private var nextSample: DispatchWorkItem?
    private var observation: Observation?

    init(interval: TimeInterval, maxDuration: TimeInterval, dependencies: SentryAppHangProfilerDependencies,
         queue: SentryDispatchQueueWrapper, persistence: Persistence? = nil, onFinished: @escaping Completion) {
        self.interval = interval
        self.maxDuration = maxDuration
        inspector = dependencies.threadInspector
        imageProvider = dependencies.debugImageProvider
        dateProvider = dependencies.dateProvider
        self.queue = queue
        self.persistence = persistence
        self.onFinished = onFinished
    }

    func observe(_ episode: SentryAppHangEpisode) {
        let observedAt = dateProvider.date()
        switch episode.outcome {
        case .ongoing:
            let generation = sampling.withLock { $0.generation }
            queue.dispatchAsync { [self] in
                guard canSample(generation) else { return }
                if episode.isReportingEligible, observation == nil, let persistence {
                    observation = Observation(episode: episode, firstObservedAt: observedAt, lastWriteUptime: dateProvider.systemUptime())
                    // A reportable hang may have no usable stack yet, or sampling may already be over.
                    persistence.queue.dispatchAsync {
                        _ = persistence.store.record(episode, observedAt: observedAt, context: persistence.context)
                    }
                }
                guard episode.isSamplingEligible, recording == nil else { return }
                startRecording(id: .init(rawValue: episode.id), createdAt: observedAt)
                sample(generation: generation, until: dateProvider.systemUptime() + maxDuration)
            }
        case .recovered, .interrupted:
            // Invalidate queued and in-flight samples now. Another hang may start before
            // the sampling queue processes this episode's terminal update.
            sampling.withLock { $0.generation &+= 1 }
            queue.dispatchAsync { [self] in finish(episode, observedAt: observedAt) }
        }
    }

    /// Closing a subscription must not wait for an in-flight unwind. The observer may still
    /// deliver an interruption afterward, so keep the partial diagnostics available to `finish`.
    func stop() {
        sampling.withLock { $0.isStopped = true }
    }

    private func canSample(_ generation: UInt) -> Bool {
        sampling.withLock { !$0.isStopped && $0.generation == generation }
    }

    private func startRecording(id: Records.ID, createdAt: Date) {
        let capacities = SentryAppHangStore.capacities
        if let persistence {
            do {
                let backend = try SentryMmapHangPersistence(
                    id: id, createdAt: createdAt, sdkVersion: SentryMeta.versionString, capacities: capacities, store: persistence.store.collections
                )
                recording = (.mapped(id), SentryHangStackRecorder(backend: backend))
                return
            } catch {
                // The mapped backend logs the initialization failure and cleans up its partial files.
            }
        }
        let backend = SentryInMemoryHangPersistence(capacities: capacities)
        recording = (.memory(backend), SentryHangStackRecorder(backend: backend))
    }

    private func sample(generation: UInt, until deadline: TimeInterval) {
        nextSample = nil
        let started = dateProvider.systemUptime()
        guard canSample(generation) else { return }
        guard started < deadline else {
            SentrySDKLog.debug("App Hangs V3 sampling reached its duration limit")
            saveObservation(now: started, final: true)
            return
        }
        // Release temporary capture objects per sample rather than retaining them across a long hang.
        let canContinue = autoreleasepool {
            let threads = inspector.getCurrentHangThreads()
            // Don't add this sample if observation ended while the inspector was unwinding stacks.
            guard canSample(generation), let recorder = recording?.recorder else { return false }
            do {
                try record(threads: threads, using: recorder)
                return true
            } catch {
                SentrySDKLog.debug("App Hangs V3 sampling ended: stack recorder no longer accepts samples")
                return false
            }
        }
        guard canSample(generation) else { return }
        let sampledAt = dateProvider.systemUptime()
        saveObservation(now: sampledAt, final: !canContinue || sampledAt >= deadline)
        guard canContinue else { return }
        guard sampledAt < deadline else {
            SentrySDKLog.debug("App Hangs V3 sampling reached its duration limit")
            return
        }
        let now = min(dateProvider.systemUptime(), deadline)
        // Use one-shot work rather than a repeating timer so each capture can decide whether
        // to schedule another sample. Recovery or interruption only has one pending item to cancel.
        let item = DispatchWorkItem { [weak self] in self?.sample(generation: generation, until: deadline) }
        nextSample = item
        // The interval is between sample starts. Count capture and aggregation time toward it.
        queue.dispatch(after: min(max(0, interval - (now - started)), deadline - now), workItem: item)
    }

    private func record(threads: [SentryThread], using recorder: SentryHangStackRecorder) throws {
        // Worker stacks alone cannot provide the attributed hang stack.
        guard let mainFrames = threads.first(where: { $0.isMain?.boolValue == true })?.stacktrace?.frames else { return }
        var imagesByAddress: [UInt64: Records.Image] = [:]
        for image in imageProvider.getDebugImagesFromCacheForThreads(threads: threads) {
            guard let address = image.imageAddress.flatMap(Self.address), let path = image.codeFile else { continue }
            imagesByAddress[address] = .init(
                path: path, debugUUID: image.debugID.flatMap(UUID.init(uuidString:)), loadAddress: address,
                size: image.imageSize?.uint64Value ?? 0, preferredLoadAddress: image.imageVmAddress.flatMap(Self.address)
            )
        }
        let mainStack = capturedStack(mainFrames, images: imagesByAddress)
        guard !mainStack.isEmpty else { return }
        try recorder.recordStack(mainStack, forThread: Self.mainThreadID)

        for thread in threads where thread.isMain?.boolValue != true && thread.current?.boolValue != true {
            guard let threadID = thread.threadId?.uint64Value, threadID != Self.mainThreadID,
                  let frames = thread.stacktrace?.frames else { continue }
            try recorder.recordStack(capturedStack(frames, images: imagesByAddress), forThread: threadID)
        }
    }

    private func capturedStack(_ frames: [Frame], images: [UInt64: Records.Image]) -> [Records.CapturedFrame] {
        frames.compactMap { frame in
            guard let address = frame.instructionAddress.flatMap(Self.address) else { return nil }
            let image = frame.imageAddress.flatMap(Self.address).flatMap { images[$0] }
            if let image, let isInApp = frame.inApp?.boolValue { inApp[image] = isInApp }
            return .init(instructionAddress: address, image: image)
        }
    }

    private static func address(_ value: String) -> UInt64? {
        guard value.hasPrefix("0x") || value.hasPrefix("0X") else { return nil }
        return UInt64(value.dropFirst(2), radix: 16)
    }

    private func saveObservation(now: TimeInterval, final: Bool = false) {
        guard let persistence, let observation, final || now - observation.lastWriteUptime >= Observation.writeInterval else { return }
        self.observation?.lastWriteUptime = now
        let observedAt = dateProvider.date()
        persistence.queue.dispatchAsync {
            persistence.store.updateObservation(of: observation.episode, firstObservedAt: observation.firstObservedAt,
                                                observedAt: observedAt, context: persistence.context)
        }
    }

    private func finish(_ episode: SentryAppHangEpisode, observedAt: Date) {
        nextSample?.cancel()
        nextSample = nil
        observation = nil
        let samples = recording?.samples
        // Drop the recorder (and its mmap writer) before opening a read-only view.
        recording = nil
        let inApp = self.inApp
        self.inApp.removeAll()
        guard episode.isReportingEligible else {
            if case .mapped(let id) = samples { persistence?.store.collections.removeDirectory(for: id) }
            return
        }
        let complete = { [persistence, onFinished] in
            if let persistence {
                guard persistence.store.record(episode, observedAt: observedAt, context: persistence.context) != nil else { return }
            }
            let payload: SentryAppHangFlameGraph.Payload?
            do {
                switch samples {
                case .mapped(let id):
                    payload = try persistence.map { try $0.store.readCollection(id: id) }
                        .flatMap { try SentryAppHangFlameGraph.makePayload(from: $0) { inApp[$0] } }
                case .memory(let backend):
                    payload = SentryAppHangFlameGraph.makePayload(images: backend.images, frames: backend.frames, nodes: backend.nodes,
                                                                 attributedThreadID: Self.mainThreadID, inApp: inApp)
                case nil:
                    payload = nil
                }
            } catch {
                onFinished(episode, .failure(.persistence(error)))
                return
            }
            if let persistence { Self.stageRecovery(episode, samples: samples, payload: payload, store: persistence.store) }
            onFinished(episode, payload.map { .success($0) } ?? .failure(.missingMainThread))
        }
        if let persistence {
            persistence.queue.dispatchAsync(complete)
        } else {
            complete()
        }
    }

    private static func stageRecovery(_ episode: SentryAppHangEpisode, samples: RecordedSamples?, payload: SentryAppHangFlameGraph.Payload?, store: SentryAppHangStore) {
        guard episode.outcome == .recovered else { return }
        switch samples {
        case .mapped:
            store.stageRecovery(episodeID: episode.id)
        case .memory:
            if let payload { store.stageRecovery(episodeID: episode.id, memoryDiagnostic: payload) }
        case nil:
            break
        }
    }
}
