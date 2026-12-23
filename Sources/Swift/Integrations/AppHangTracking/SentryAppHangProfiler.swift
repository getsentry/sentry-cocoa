internal import _SentryPrivate
import Foundation

typealias SentryAppHangProfilerDependencies = ThreadInspectorProvider & DebugImageProvider & DateProviderProvider

/// Collects one profile at a time for an active V3 subscription. Capture and aggregation run
/// on the sampling queue, never in the run-loop observer or on main.
final class SentryAppHangProfiler {
    private typealias Records = SentryHangPersistence
    // Reserve zero for the attributed tree, independently of the kernel's ID for the main thread.
    private static let mainThreadID: UInt64 = 0

    // The node cap covers the benchmarked sampling workload and stays below the observed
    // jump in heap usage (see PR #9864). Frame and image caps match it to allow one distinct
    // frame per node and one distinct image per frame. The string budget is an arbitrary
    // limit on UTF-8 image paths, not a measured threshold.
    private static let capacities = Records.Capacities(images: 20_000, frames: 20_000, nodes: 20_000, stringBytes: 4 * 1_024 * 1_024)

    enum Failure: Error {
        case missingMainThread
    }

    typealias Diagnostic = Result<SentryAppHangFlameGraph.Payload, Failure>
    typealias Completion = (SentryAppHangEpisode, Diagnostic) -> Void

    private let interval: TimeInterval
    private let maxDuration: TimeInterval
    private let inspector: SentryThreadInspector
    private let imageProvider: SentryDebugImageProvider
    private let dateProvider: SentryCurrentDateProvider
    private let queue: SentryDispatchQueueWrapper
    private let onFinished: Completion

    private struct SamplingState {
        var generation: UInt = 0
        var isStopped = false
    }

    private let sampling = SentryMutex(SamplingState())

    // The serial sampling queue owns this state so unwinding stays off the main thread and each
    // episode is finalized before the next starts recording. A recording mutex would serialize
    // access but would not provide that ordering or move work off the caller's thread. The mutex
    // above only guards invalidation, so stop() does not have to wait for an in-flight unwind.
    // Keep the recording after sampling stops so a later reporting-threshold update can't start
    // a second profile for the same hang.
    private var recording: (backend: SentryInMemoryHangPersistence, recorder: SentryHangStackRecorder)?
    private var inApp: [Records.Image: Bool] = [:]
    private var nextSample: DispatchWorkItem?

    init(interval: TimeInterval, maxDuration: TimeInterval, dependencies: SentryAppHangProfilerDependencies,
         queue: SentryDispatchQueueWrapper, onFinished: @escaping Completion) {
        self.interval = interval
        self.maxDuration = maxDuration
        inspector = dependencies.threadInspector
        imageProvider = dependencies.debugImageProvider
        dateProvider = dependencies.dateProvider
        self.queue = queue
        self.onFinished = onFinished
    }

    func observe(_ episode: SentryAppHangEpisode) {
        switch episode.outcome {
        case .ongoing:
            guard episode.isSamplingEligible else { return }
            let generation = sampling.withLock { $0.generation }
            queue.dispatchAsync { [self] in
                guard recording == nil, canSample(generation) else { return }
                let backend = SentryInMemoryHangPersistence(capacities: Self.capacities)
                recording = (backend, SentryHangStackRecorder(backend: backend))
                sample(generation: generation, until: dateProvider.systemUptime() + maxDuration)
            }
        case .paused, .backgrounded:
            sampling.withLock { $0.generation &+= 1 }
            queue.dispatchAsync { [self] in
                nextSample?.cancel()
                nextSample = nil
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
        guard canContinue else { return }
        let now = dateProvider.systemUptime()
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

    private func finish(_ episode: SentryAppHangEpisode) {
        nextSample?.cancel()
        nextSample = nil
        defer {
            recording = nil
            inApp.removeAll()
        }
        guard episode.isReportingEligible else { return }
        guard let backend = recording?.backend,
              let payload = SentryAppHangFlameGraph.makePayload(
                images: backend.images, frames: backend.frames, nodes: backend.nodes,
                attributedThreadID: Self.mainThreadID, inApp: inApp
              ) else {
            onFinished(episode, .failure(.missingMainThread))
            return
        }
        onFinished(episode, .success(payload))
    }
}
