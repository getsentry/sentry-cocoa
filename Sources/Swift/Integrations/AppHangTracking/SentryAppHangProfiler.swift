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
        case persistence(SentryAppHangStore.DiagnosticEncodingFailure)
    }

    typealias Diagnostic = Result<SentryAppHangFlameGraph.Payload, Failure>
    typealias Completion = (SentryAppHangEpisode, Diagnostic) -> Void

    struct Persistence {
        let store: SentryAppHangStore
        let context: () -> SentryAppHangRecord.Context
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
    private var persistedEpisodeID: UUID?
    private var lastCheckpoint: TimeInterval?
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
        switch episode.outcome {
        case .ongoing:
            let generation = sampling.withLock { $0.generation }
            queue.dispatchAsync { [self] in
                guard canSample(generation) else { return }
                if episode.isReportingEligible, persistedEpisodeID == nil, let persistence {
                    persistedEpisodeID = persistence.store.record(episode, observedAt: dateProvider.date(), context: persistence.context)?.id
                    checkpoint(now: dateProvider.systemUptime())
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
            queue.dispatchAsync { [self] in finish(episode) }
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
            checkpoint(now: started)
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
        let now = dateProvider.systemUptime()
        if lastCheckpoint.map({ now - $0 >= 1 }) != false || now >= deadline || !canContinue {
            checkpoint(now: now)
        }
        guard canContinue else { return }
        guard now < deadline else {
            SentrySDKLog.debug("App Hangs V3 sampling reached its duration limit")
            return
        }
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

    private func checkpoint(now: TimeInterval) {
        guard let persistence, let persistedEpisodeID, graphChanged else { return }
        lastCheckpoint = now
        graphChanged = false
        if let payload = makePayload() {
            _ = persistence.store.writeDiagnostic(payload, episodeID: persistedEpisodeID, observedAt: dateProvider.date())
        }
    }

    private func makePayload() -> SentryAppHangFlameGraph.Payload? {
        guard let backend = recording?.backend else { return nil }
        return SentryAppHangFlameGraph.makePayload(
            images: backend.images, frames: backend.frames, nodes: backend.nodes,
            attributedThreadID: Self.mainThreadID, inApp: inApp
        )
    }

    private func finish(_ episode: SentryAppHangEpisode) {
        nextSample?.cancel()
        nextSample = nil
        defer {
            recording = nil
            inApp.removeAll()
            graphChanged = false
            persistedEpisodeID = nil
            lastCheckpoint = nil
        }
        guard episode.isReportingEligible else { return }
        if let persistence {
            guard persistence.store.record(episode, observedAt: dateProvider.date(), context: persistence.context) != nil else { return }
        }
        guard let payload = makePayload() else {
            onFinished(episode, .failure(.missingMainThread))
            return
        }
        if let persistence, case .failure(let failure) = persistence.store.writeDiagnostic(payload, episodeID: episode.id) {
            onFinished(episode, .failure(.persistence(failure)))
            return
        }
        onFinished(episode, .success(payload))
    }
}
