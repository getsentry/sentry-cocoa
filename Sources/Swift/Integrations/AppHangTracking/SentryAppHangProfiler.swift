internal import _SentryPrivate
import Foundation

typealias SentryAppHangProfilerDependencies = ThreadInspectorProvider & DebugImageProvider & DateProviderProvider & AppHangProfilerQueueProvider & AppHangStoreProvider

/// Collects one profile at a time across consecutive episodes. Capture and aggregation run
/// on the sampling queue, never in the run-loop observer or on main.
final class SentryAppHangProfiler {
    private typealias Records = SentryHangPersistence
    private static let mainThreadID = SentryAppHangFlameGraph.mainThreadID

    typealias Diagnostic = SentryAppHangStore.DiagnosticResult
    typealias Completion = (SentryAppHangEpisode, Diagnostic) -> Void

    private let interval: TimeInterval
    private let maxDuration: TimeInterval
    private let inspector: SentryThreadInspector
    private let imageProvider: SentryDebugImageProvider
    private let dateProvider: SentryCurrentDateProvider
    private let stackSamplingQueue: SentryDispatchQueueWrapper
    private let episodeProcessingQueue: SentryDispatchQueueWrapper
    private let store: SentryAppHangStore

    private struct SamplingState {
        var generation: UInt = 0
        var startedAt: Date?
        var endedAt: Date?

        mutating func end(at date: Date) {
            guard let startedAt, endedAt == nil else { return }
            endedAt = max(startedAt, date)
        }

        mutating func snapshot(for episode: SentryAppHangEpisode) -> Self {
            guard episode.outcome != .ongoing else { return self }
            // Invalidate queued and in-flight samples before waiting for either queue.
            generation &+= 1
            end(at: episode.observedAt)
            let snapshot = self
            if episode.outcome == .recovered || episode.outcome == .interrupted {
                startedAt = nil
                endedAt = nil
            }
            return snapshot
        }
    }

    private let sampling = SentryMutex(SamplingState())

    // Stack sampling queue only. Keep the recorder until finalization so progress cannot restart sampling.
    private var recorder: SentryHangStackRecorder?
    private var nextSample: DispatchWorkItem?

    init?(interval: TimeInterval, maxDuration: TimeInterval, dependencies: SentryAppHangProfilerDependencies) {
        guard let store = dependencies.appHangStore else { return nil }
        self.store = store
        self.interval = interval
        self.maxDuration = maxDuration
        inspector = dependencies.threadInspector
        imageProvider = dependencies.debugImageProvider
        dateProvider = dependencies.dateProvider
        stackSamplingQueue = dependencies.appHangStackSamplingQueue
        episodeProcessingQueue = dependencies.appHangEpisodeProcessingQueue
    }

    func observe(_ update: SentryAppHangObservation.Update, onFinished: @escaping Completion) {
        let episode = update.episode
        let snapshot = sampling.withLock { $0.snapshot(for: episode) }
        episodeProcessingQueue.dispatchAsync { [self] in
            store.record(update, profiling: (snapshot.startedAt, snapshot.endedAt))
            switch episode.outcome {
            case .ongoing:
                guard update.isSamplingEligible, snapshot.startedAt == nil else { return }
                stackSamplingQueue.dispatchAsync { [self] in startSampling(episode.id, generation: snapshot.generation) }
            case .paused, .backgrounded:
                stackSamplingQueue.dispatchAsync { [self] in cancelNextSample() }
            case .recovered, .interrupted:
                stackSamplingQueue.dispatchAsync { [self] in finish(episode, onFinished: onFinished) }
            }
        }
    }

    /// Cancel in-flight work immediately even if the interruption is queued behind a callback.
    func stopSampling() {
        let now = dateProvider.date()
        sampling.withLock { state in
            state.generation &+= 1
            state.end(at: now)
        }
    }

    private func canSample(_ generation: UInt) -> Bool {
        sampling.withLock { $0.generation == generation }
    }

    private func startSampling(_ episodeID: UUID, generation: UInt) {
        guard recorder == nil, canSample(generation), let recorder = store.makeRecorder(for: episodeID) else { return }
        // The episode may have ended while allocating the recorder's indexes.
        let now = dateProvider.date()
        guard sampling.withLock({ state in
            guard state.generation == generation else { return false }
            state.startedAt = now
            return true
        }) else { return }
        self.recorder = recorder
        sample(generation: generation, until: dateProvider.systemUptime() + maxDuration)
    }

    private func endSampling(generation: UInt) {
        let now = dateProvider.date()
        sampling.withLock { state in
            if state.generation == generation { state.end(at: now) }
        }
    }

    private func cancelNextSample() {
        nextSample?.cancel()
        nextSample = nil
    }

    private func sample(generation: UInt, until deadline: TimeInterval) {
        nextSample = nil
        let started = dateProvider.systemUptime()
        guard canSample(generation) else { return }
        guard started < deadline else {
            endSampling(generation: generation)
            SentrySDKLog.debug("App Hangs V3 sampling reached its duration limit")
            return
        }
        // Release temporary capture objects per sample rather than retaining them across a long hang.
        let canContinue = autoreleasepool {
            let threads = inspector.getCurrentHangThreads()
            // Don't add this sample if observation ended while the inspector was unwinding stacks.
            guard canSample(generation), let recorder else { return false }
            do {
                try record(threads: threads, using: recorder)
                return true
            } catch {
                SentrySDKLog.debug("App Hangs V3 sampling ended: stack recorder no longer accepts samples")
                return false
            }
        }
        guard canContinue else {
            endSampling(generation: generation)
            return
        }
        let now = dateProvider.systemUptime()
        guard now < deadline else {
            endSampling(generation: generation)
            SentrySDKLog.debug("App Hangs V3 sampling reached its duration limit")
            return
        }
        // Use one-shot work rather than a repeating timer so each capture can decide whether
        // to schedule another sample. Recovery or interruption only has one pending item to cancel.
        let item = DispatchWorkItem { [weak self] in self?.sample(generation: generation, until: deadline) }
        nextSample = item
        // The interval is between sample starts. Count capture and aggregation time toward it.
        stackSamplingQueue.dispatch(after: min(max(0, interval - (now - started)), deadline - now), workItem: item)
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
            var image = frame.imageAddress.flatMap(Self.address).flatMap { images[$0] }
            image?.inApp = frame.inApp?.boolValue
            return .init(instructionAddress: address, image: image)
        }
    }

    private static func address(_ value: String) -> UInt64? {
        guard value.hasPrefix("0x") || value.hasPrefix("0X") else { return nil }
        return UInt64(value.dropFirst(2), radix: 16)
    }

    private func finish(_ episode: SentryAppHangEpisode, onFinished: @escaping Completion) {
        cancelNextSample()
        recorder = nil
        store.finishRecording(for: episode.id) { result in
            onFinished(episode, result)
        }
    }
}
