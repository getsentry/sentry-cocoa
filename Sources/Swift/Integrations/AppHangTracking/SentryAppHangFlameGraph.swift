internal import _SentryPrivate
import Foundation

/// Aggregates snapshots directly into the flat flame graph tables. No raw snapshots are retained.
struct SentryAppHangFlameGraph {
    private typealias WireGraph = SentryRelayWireFormat.Attachments.FlameGraph
    private typealias WireFrame = SentryRelayWireFormat.Profiling.V2.Frame
    private typealias WireImage = SentryRelayWireFormat.EventPayloads.DebugMeta.Image

    enum Failure: Error {
        case missingMainThread
        case encodingFailed
        case attachmentTooLarge
    }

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

    /// - SeeAlso: https://develop.sentry.dev/sdk/telemetry/attachments/#flame-graph-validation-and-limits
    static let byteLimit = 10 * 1_024 * 1_024

    private let byteLimit: Int
    private let encoder = JSONEncoder()
    private var bytesRemaining: Int
    private var frames: [WireFrame] = []
    private var frameIndices: [FrameKey: Int] = [:]
    private var images: [WireImage] = []
    private var imageAddresses: Set<String> = []
    private var nodes: [Node] = []
    private var trees: [Tree] = []
    private var treeIndices: [ThreadKey: Int] = [:]

    init(byteLimit: Int = Self.byteLimit) {
        self.byteLimit = min(byteLimit, Self.byteLimit)
        // The fixed envelope fields and the empty table delimiters occupy under 128 bytes.
        bytesRemaining = self.byteLimit - 128
    }

    /// Returns false at the collection limit, keeping any prefix already admitted to the graph.
    mutating func append(threads: [SentryThread], images: [DebugMeta]) -> Bool {
        // Prioritize the attributed tree, and skip snapshots without a usable main stack.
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

    func encode() throws -> Data {
        guard treeIndices[.main] != nil else { throw Failure.missingMainThread }
        let payload = WireGraph(
            frames: frames,
            nodes: nodes.map { node in
                WireGraph.Node(frameID: .init(node.frame), sampleCount: node.sampleCount,
                               children: node.children.isEmpty ? nil : node.children.values.sorted().map { .init($0) })
            },
            trees: trees.map { tree in
                WireGraph.Tree(roots: tree.roots.values.sorted().map { .init($0) }, threadAttributed: tree.isMain)
            },
            debugMeta: .init(images: images)
        )
        guard let data = try? encoder.encode(payload) else { throw Failure.encodingFailed }
        guard data.count <= byteLimit else { throw Failure.attachmentTooLarge }
        return data
    }

    private mutating func append(stack: [Frame], thread: ThreadKey, images: [String: DebugMeta]) -> Bool {
        var parent: Int?
        for frame in stack {
            guard let address = frame.instructionAddress else { continue }
            let key = FrameKey(frame: .init(instructionAddress: address, package: frame.package, inApp: frame.inApp?.boolValue), imageAddress: frame.imageAddress)
            let knownFrame = frameIndices[key]
            if let frameIndex = knownFrame, let existing = existingNode(for: frameIndex, thread: thread, parent: parent) {
                let count = nodes[existing].sampleCount
                guard count < Int.max, Int64(count) < 9_007_199_254_740_991 else { return false }
                nodes[existing].sampleCount += 1
                parent = existing
                continue
            }
            guard let node = insert(frame: key, images: images, knownFrame: knownFrame, thread: thread, parent: parent) else { return false }
            parent = node
        }
        return true
    }

    private func existingNode(for frame: Int, thread: ThreadKey, parent: Int?) -> Int? {
        if let parent { return nodes[parent].children[frame] }
        return treeIndices[thread].flatMap { trees[$0].roots[frame] }
    }

    private mutating func insert(frame: FrameKey, images: [String: DebugMeta], knownFrame: Int?, thread: ThreadKey, parent: Int?) -> Int? {
        // Each node owns one incoming index. Reserve space for its JSON fields, separators,
        // and the widest decimal frame index, sample count, and incoming index.
        var cost = 112
        let knownTree = treeIndices[thread]
        if knownTree == nil { cost += 64 }
        if knownFrame == nil {
            guard let encoded = try? encoder.encode(frame.frame) else { return nil }
            cost += encoded.count + 1
        }
        let imageAddress = frame.imageAddress
        let newImage = imageAddress.flatMap { imageAddresses.contains($0) ? nil : images[$0] }.map { image in
            WireImage(type: image.type, debugID: image.debugID, codeFile: image.codeFile,
                      imageAddress: image.imageAddress, imageSize: image.imageSize?.uint64Value, imageVmAddress: image.imageVmAddress)
        }
        if let newImage {
            guard let encoded = try? encoder.encode(newImage) else { return nil }
            cost += encoded.count + 1
        }
        guard cost <= bytesRemaining else { return nil }
        bytesRemaining -= cost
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
