/// Builds the wire payload from trusted collection records, without retaining their writer or recorder.
/// Disk recovery must validate references and parent ordering before projecting recovered records.
enum SentryAppHangFlameGraph {
    typealias Payload = SentryRelayWireFormat.Attachments.FlameGraph

    // Reserve zero for the attributed tree, independently of the kernel's ID for the main thread.
    static let mainThreadID: UInt64 = 0

    static func makePayload(
        images: [SentryHangPersistence.Image], frames: [SentryHangPersistence.Frame],
        nodes: [SentryHangPersistence.Node], attributedThreadID: UInt64
    ) -> Payload? {
        guard let counts = inclusiveCounts(for: nodes) else { return nil }
        var nodeIndices: [Int: Int] = [:]
        var frameIndices: [Int: Int] = [:]
        var retainedFrames: [SentryHangPersistence.Frame] = []
        var indicesByThread: [UInt64: Int] = [:]
        var trees: [(threadID: UInt64, roots: [Payload.Node.Index])] = []
        var children: [[Payload.Node.Index]] = []
        var payloadNodes: [(frame: Payload.FrameIndex, count: Int)] = []

        for index in nodes.indices where counts[index] > 0 {
            // A failed observation can leave records with no samples ending at or below them.
            let identity = nodes[index].identity
            let frameIndex = identity.frameID.rawValue
            let payloadFrameIndex = frameIndices[frameIndex] ?? retainedFrames.count
            if payloadFrameIndex == retainedFrames.count {
                frameIndices[frameIndex] = payloadFrameIndex
                retainedFrames.append(frames[frameIndex])
            }

            let nodeIndex = payloadNodes.count
            nodeIndices[index] = nodeIndex
            payloadNodes.append((.init(payloadFrameIndex), Int(counts[index])))
            children.append([])
            switch identity.parent {
            case .root(let threadID):
                let treeIndex = indicesByThread[threadID] ?? trees.count
                if treeIndex == trees.count {
                    indicesByThread[threadID] = treeIndex
                    trees.append((threadID, []))
                }
                trees[treeIndex].roots.append(.init(nodeIndex))
            case .node(let parent):
                if let parentIndex = nodeIndices[parent.rawValue] {
                    children[parentIndex].append(.init(nodeIndex))
                }
            }
        }

        guard indicesByThread[attributedThreadID] != nil else { return nil }
        return Payload(
            frames: retainedFrames.map { frame in
                let image = frame.imageID.map { images[$0.rawValue] }
                return .init(instructionAddress: address(frame.instructionAddress), package: image?.path, inApp: image?.inApp)
            },
            nodes: payloadNodes.enumerated().map { index, node in
                .init(frameID: node.frame, sampleCount: node.count, children: children[index].isEmpty ? nil : children[index])
            },
            trees: trees.map { .init(roots: $0.roots, threadAttributed: $0.threadID == attributedThreadID) },
            debugMeta: debugMeta(images: images, frames: retainedFrames)
        )
    }

    private static func inclusiveCounts(for nodes: [SentryHangPersistence.Node]) -> [UInt64]? {
        let maximumCount = min(UInt64(Int.max), 9_007_199_254_740_991)
        var counts = nodes.map(\.exclusiveSampleCount)
        for index in nodes.indices.reversed() {
            guard counts[index] <= maximumCount else { return nil }
            if case .node(let parent) = nodes[index].identity.parent {
                // The recorder appends a parent before its children, so a reverse pass sums each subtree.
                guard counts[parent.rawValue] <= maximumCount - counts[index] else { return nil }
                counts[parent.rawValue] += counts[index]
            }
        }
        return counts
    }

    private static func debugMeta(
        images: [SentryHangPersistence.Image], frames: [SentryHangPersistence.Frame]
    ) -> SentryRelayWireFormat.EventPayloads.DebugMeta {
        let imageIndices = Set(frames.compactMap { $0.imageID?.rawValue })
        return .init(images: imageIndices.sorted().map { index in
            let image = images[index]
            return .init(
                type: "macho", debugID: image.debugUUID?.uuidString.lowercased(), codeFile: image.path,
                imageAddress: address(image.loadAddress), imageSize: image.size,
                imageVmAddress: image.preferredLoadAddress.map(address)
            )
        })
    }

    private static func address(_ value: UInt64) -> String {
        "0x" + String(value, radix: 16)
    }
}
