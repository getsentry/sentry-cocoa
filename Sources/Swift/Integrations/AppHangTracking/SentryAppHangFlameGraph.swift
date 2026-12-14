internal import _SentryPrivate
import Foundation

/// Aggregates snapshots directly into the flat flame graph tables. No raw snapshots are retained.
/// - SeeAlso: https://develop.sentry.dev/sdk/telemetry/attachments/#flame-graph-validation-and-limits
struct SentryAppHangFlameGraph {
    typealias Payload = SentryRelayWireFormat.Attachments.FlameGraph
    private typealias WireFrame = SentryRelayWireFormat.Profiling.V2.Frame
    private typealias WireImage = SentryRelayWireFormat.EventPayloads.DebugMeta.Image

    /// At the default cadence (50 ms for 10 seconds), the iPhone 14 benchmark suggests
    /// about 19,000 frame occurrences before deduplication. A 20,000-node cap covers that
    /// workload while staying below the jump in heap usage observed at 24,577 unique frames
    /// on macOS. Count nodes rather than unique frames because each distinct path costs memory.
    /// - SeeAlso: https://github.com/getsentry/sentry-cocoa/pull/9864 for the benchmark and results.
    private static let maxNodes = 20_000

    private enum ThreadKey: Hashable {
        case main
        // The inspector supplies an enumeration index, not a process-lifetime thread ID.
        case worker(index: NSNumber?, name: String?)
    }

    private struct FrameKey: Hashable {
        let frame: WireFrame
        let imageAddress: String?
    }

    private struct Tree {
        let isMain: Bool
        var roots: [Int: Int] = [:]
    }

    private struct Node {
        let frame: Int
        var sampleCount = 1
        var children: [Int: Int] = [:]
    }

    private var frames: [WireFrame] = []
    private var frameIndices: [FrameKey: Int] = [:]
    private var images: [WireImage] = []
    private var imageAddresses: Set<String> = []
    private var nodes: [Node] = []
    private var trees: [Tree] = []
    private var treeIndices: [ThreadKey: Int] = [:]

    /// Returns false at a collection limit, retaining the valid prefix for the terminal update.
    mutating func append(threads: [SentryThread], images: [DebugMeta]) -> Bool {
        guard nodes.count < Self.maxNodes else { return false }
        // Worker stacks alone can't provide the attributed hang stack, so skip the entire snapshot
        // if the main thread has no usable frames.
        guard let main = threads.first(where: { $0.isMain?.boolValue == true }),
              let mainStack = main.stacktrace?.frames,
              mainStack.contains(where: { $0.instructionAddress != nil }) else { return true }
        var imagesByAddress: [String: DebugMeta] = [:]
        for image in images {
            if let address = image.imageAddress { imagesByAddress[address] = image }
        }
        guard append(stack: mainStack, thread: .main, images: imagesByAddress) else { return false }
        for thread in threads where thread.isMain?.boolValue != true {
            guard let stack = thread.stacktrace?.frames else { continue }
            guard append(stack: stack, thread: .worker(index: thread.threadId, name: thread.name), images: imagesByAddress) else { return false }
        }
        return true
    }

    /// Returns a snapshot that callers can retain without ending collection.
    func makePayload() -> Payload? {
        guard treeIndices[.main] != nil else { return nil }
        return Payload(
            frames: frames,
            nodes: nodes.map { node in
                Payload.Node(
                    frameID: .init(node.frame),
                    sampleCount: node.sampleCount,
                    children: node.children.isEmpty ? nil : node.children.values.sorted().map {
                        .init($0)
                    }
                )
            },
            trees: trees.map { tree in
                Payload.Tree(roots: tree.roots.values.sorted().map { .init($0) }, threadAttributed: tree.isMain)
            },
            debugMeta: .init(images: images)
        )
    }

    private mutating func append(stack: [Frame], thread: ThreadKey, images: [String: DebugMeta]) -> Bool {
        var parent: Int?
        for frame in stack {
            guard let address = frame.instructionAddress else { continue }
            let key = FrameKey(
                frame: .init(
                    instructionAddress: address,
                    package: frame.package,
                    inApp: frame.inApp?.boolValue
                ),
                imageAddress: frame.imageAddress
            )
            let knownFrame = frameIndices[key]
            if let frameIndex = knownFrame, let existing = existingNode(for: frameIndex, thread: thread, parent: parent) {
                let count = nodes[existing].sampleCount
                // The wire format caps sample counts at JavaScript's largest safe integer.
                guard count < Int.max, Int64(count) < 9_007_199_254_740_991 else { return false }
                nodes[existing].sampleCount += 1
                parent = existing
                continue
            }
            parent = insert(frame: key, images: images, knownFrame: knownFrame, thread: thread, parent: parent)
            guard nodes.count < Self.maxNodes else { return false }
        }
        return true
    }

    private func existingNode(for frame: Int, thread: ThreadKey, parent: Int?) -> Int? {
        if let parent { return nodes[parent].children[frame] }
        return treeIndices[thread].flatMap { trees[$0].roots[frame] }
    }

    private mutating func insert(frame: FrameKey, images: [String: DebugMeta], knownFrame: Int?, thread: ThreadKey, parent: Int?) -> Int {
        let knownTree = treeIndices[thread]
        let imageAddress = frame.imageAddress
        let newImage = imageAddress.flatMap { imageAddresses.contains($0) ? nil : images[$0] }.map { image in
            WireImage(
                type: image.type,
                debugID: image.debugID,
                codeFile: image.codeFile,
                imageAddress: image.imageAddress,
                imageSize: image.imageSize?.uint64Value,
                imageVmAddress: image.imageVmAddress
            )
        }
        if let newImage, let imageAddress {
            self.images.append(newImage)
            imageAddresses.insert(imageAddress)
        }
        let frameIndex = knownFrame ?? frames.count
        if knownFrame == nil {
            frames.append(frame.frame)
            frameIndices[frame] = frameIndex
        }
        let index = nodes.count
        nodes.append(.init(frame: frameIndex))
        // Each node has one incoming reference: either from its caller or from its tree's roots.
        if let parent {
            nodes[parent].children[frameIndex] = index
        } else {
            let treeIndex = knownTree ?? trees.count
            if knownTree == nil {
                treeIndices[thread] = treeIndex
                trees.append(.init(isMain: thread == .main))
            }
            trees[treeIndex].roots[frameIndex] = index
        }
        return index
    }
}
