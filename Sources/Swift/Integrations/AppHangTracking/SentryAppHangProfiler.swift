internal import _SentryPrivate
import Foundation

typealias SentryAppHangProfilerDependencies = ThreadInspectorProvider & DebugImageProvider & DateProviderProvider

/// Collects one profile at a time for an active V3 subscription. Capture and aggregation run
/// on the sampling queue, never in the run-loop observer or on main.
final class SentryAppHangProfiler {
    private typealias Records = SentryHangPersistence
    // Reserve zero for the attributed tree, independently of the kernel's ID for the main thread.
    private static let mainThreadID: UInt64 = 0
    private static let capacities = Records.Capacities(images: 20_000, frames: 20_000, nodes: 20_000, stringBytes: 4 * 1_024 * 1_024)

    enum Failure: Error {
        case missingMainThread
        case persistence(SentryAppHangStore.DiagnosticFailure)
    }

    typealias Diagnostic = Result<SentryAppHangFlameGraph.Payload, Failure>
    typealias Completion = (SentryAppHangEpisode, Diagnostic) -> Void

    struct Persistence {
        let store: SentryAppHangStore
        let queue: SentryDispatchQueueWrapper
        let context: () -> SentryAppHangRecord.Context
    }

    private struct Checkpoint {
        static let interval: TimeInterval = 1

        let episode: SentryAppHangEpisode
        let firstObservedAt: Date
        var lastAttempt: TimeInterval?
        var isWriting = false
        var pendingFinal: Date?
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
    private var recording: (backend: SentryInMemoryHangPersistence, recorder: SentryHangStackRecorder)?
    private var inApp: [Records.Image: Bool] = [:]
    private var nextSample: DispatchWorkItem?
    private var checkpoint: Checkpoint?
    private var graphChanged = false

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
                if episode.isReportingEligible, checkpoint == nil, let persistence {
                    checkpoint = Checkpoint(episode: episode, firstObservedAt: observedAt)
                    // Start writing the evidence before preparing the graph. A reportable
                    // hang may not have a usable stack yet, or sampling may already be over.
                    persistence.queue.dispatchAsync {
                        _ = persistence.store.record(episode, observedAt: observedAt, context: persistence.context)
                    }
                    saveCheckpoint(now: dateProvider.systemUptime())
                }
                guard episode.isSamplingEligible, recording == nil else { return }
                let backend = SentryInMemoryHangPersistence(capacities: Self.capacities)
                recording = (backend, SentryHangStackRecorder(backend: backend))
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

    private func sample(generation: UInt, until deadline: TimeInterval) {
        nextSample = nil
        let started = dateProvider.systemUptime()
        guard canSample(generation) else { return }
        guard started < deadline else {
            SentrySDKLog.debug("App Hangs V3 sampling reached its duration limit")
            saveCheckpoint(now: started, final: true)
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
        saveCheckpoint(now: sampledAt, final: !canContinue || sampledAt >= deadline)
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
        graphChanged = true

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

    private static func makePayload(
        backend: SentryInMemoryHangPersistence, inApp: [Records.Image: Bool]
    ) -> SentryAppHangFlameGraph.Payload? {
        SentryAppHangFlameGraph.makePayload(
            images: backend.images, frames: backend.frames, nodes: backend.nodes,
            attributedThreadID: Self.mainThreadID, inApp: inApp
        )
    }

    private func saveCheckpoint(now: TimeInterval, final: Bool = false) {
        guard let persistence, let checkpoint else { return }
        if checkpoint.isWriting {
            // Periodic updates can wait for the next sample. At the limit there won't
            // be another sample, so remember when we stopped, not a second snapshot.
            if final { self.checkpoint?.pendingFinal = dateProvider.date() }
            return
        }
        guard graphChanged else { return }
        if !final, let last = checkpoint.lastAttempt, now - last < Checkpoint.interval { return }
        guard let backend = recording?.backend, let payload = Self.makePayload(backend: backend, inApp: inApp) else { return }
        let observedAt = checkpoint.pendingFinal ?? dateProvider.date()
        self.checkpoint?.pendingFinal = nil
        self.checkpoint?.lastAttempt = now
        self.checkpoint?.isWriting = true
        graphChanged = false

        persistence.queue.dispatchAsync { [weak self, queue] in
            let result = persistence.store.checkpoint(
                payload, for: checkpoint.episode, firstObservedAt: checkpoint.firstObservedAt,
                observedAt: observedAt, context: persistence.context
            )
            queue.dispatchAsync { [weak self] in
                guard let self, self.checkpoint?.episode.id == checkpoint.episode.id else { return }
                self.checkpoint?.isWriting = false
                if case .failure = result { graphChanged = true }
                if self.checkpoint?.pendingFinal != nil {
                    saveCheckpoint(now: dateProvider.systemUptime(), final: true)
                }
            }
        }
    }

    private func finish(_ episode: SentryAppHangEpisode, observedAt: Date) {
        nextSample?.cancel()
        nextSample = nil
        defer {
            recording = nil
            inApp.removeAll()
            graphChanged = false
            checkpoint = nil
        }
        guard episode.isReportingEligible else { return }
        // The backend is no longer mutated. Transfer it to the writer, behind any
        // outstanding checkpoint, and persist the outcome before handing off to capture.
        let needsWrite = graphChanged || checkpoint?.isWriting == true
        let complete = { [backend = recording?.backend, inApp, persistence, onFinished] in
            if let persistence {
                guard persistence.store.record(episode, observedAt: observedAt, context: persistence.context) != nil else { return }
            }
            guard let backend, let payload = Self.makePayload(backend: backend, inApp: inApp) else {
                onFinished(episode, .failure(.missingMainThread))
                return
            }
            if let persistence, needsWrite, case .failure(let failure) = persistence.store.writeDiagnostic(payload, episodeID: episode.id) {
                onFinished(episode, .failure(.persistence(failure)))
                return
            }
            onFinished(episode, .success(payload))
        }
        if let persistence {
            persistence.queue.dispatchAsync(complete)
        } else {
            complete()
        }
    }
}
