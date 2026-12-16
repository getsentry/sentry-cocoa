/// Projects committed collection records into the wire format after sampling has stopped.
enum SentryAppHangFlameGraph {
    typealias Payload = SentryRelayWireFormat.Attachments.FlameGraph
    // Reserve zero for the attributed tree, independently of the kernel's ID for the main thread.
    static let mainThreadID: UInt64 = 0

    private struct Records {
        let imageCount: Int
        let frameCount: Int
        let nodeCount: Int
        let image: (Int) throws -> SentryHangPersistence.Image
        let frame: (Int) throws -> SentryHangPersistence.Frame
        let node: (Int) throws -> SentryHangPersistence.Node
    }

    static func makePayload(
        images: [SentryHangPersistence.Image], frames: [SentryHangPersistence.Frame],
        nodes: [SentryHangPersistence.Node], attributedThreadID: UInt64,
        inApp: [SentryHangPersistence.Image: Bool]
    ) -> Payload? {
        let records = Records(imageCount: images.count, frameCount: frames.count, nodeCount: nodes.count,
                              image: { images[$0] }, frame: { frames[$0] }, node: { nodes[$0] })
        return try? makePayload(records: records, attributedThreadID: attributedThreadID) { inApp[$0] }
    }

    static func makePayload(from view: SentryMmapHangPersistence.ReadView, isInApp: (SentryHangPersistence.Image) -> Bool? = { _ in nil }) throws -> Payload? {
        let records = Records(imageCount: view.imageCount, frameCount: view.frameCount, nodeCount: view.nodeCount,
                              image: view.image(at:), frame: view.frame(at:), node: view.node(at:))
        // Validate committed images and frames even when no successful sample references them.
        for index in 0..<records.imageCount { _ = try records.image(index) }
        for index in 0..<records.frameCount {
            if let image = try records.frame(index).imageID, image.rawValue >= records.imageCount {
                throw SentryHangMappedStorageError.invalidLayout
            }
        }
        return try makePayload(records: records, attributedThreadID: mainThreadID, isInApp: isInApp)
    }

    private static func makePayload(records: Records, attributedThreadID: UInt64, isInApp: (SentryHangPersistence.Image) -> Bool?) throws -> Payload? {
        let counts = try inclusiveCounts(for: records)
        var nodeIndices: [Int: Int] = [:]
        var frameIndices: [Int: Int] = [:]
        var retainedFrames: [SentryHangPersistence.Frame] = []
        var indicesByThread: [UInt64: Int] = [:]
        var trees: [(threadID: UInt64, roots: [Payload.Node.Index])] = []
        var children: [[Payload.Node.Index]] = []
        var payloadNodes: [(frame: Payload.FrameIndex, count: Int)] = []

        for index in counts.indices where counts[index] > 0 {
            // A failed observation can leave records with no samples ending at or below them.
            let identity = try records.node(index).identity
            let frameIndex = identity.frameID.rawValue
            let payloadFrameIndex = frameIndices[frameIndex] ?? retainedFrames.count
            if payloadFrameIndex == retainedFrames.count {
                frameIndices[frameIndex] = payloadFrameIndex
                retainedFrames.append(try records.frame(frameIndex))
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
        let imageIndices = Set(retainedFrames.compactMap { $0.imageID?.rawValue }).sorted()
        let images = try Dictionary(uniqueKeysWithValues: imageIndices.map { ($0, try records.image($0)) })
        return Payload(
            frames: retainedFrames.map { frame in
                let image = frame.imageID.flatMap { images[$0.rawValue] }
                return .init(instructionAddress: address(frame.instructionAddress), package: image?.path, inApp: image.flatMap(isInApp))
            },
            nodes: payloadNodes.enumerated().map { index, node in
                .init(frameID: node.frame, sampleCount: node.count, children: children[index].isEmpty ? nil : children[index])
            },
            trees: trees.map { .init(roots: $0.roots, threadAttributed: $0.threadID == attributedThreadID) },
            debugMeta: debugMeta(images: imageIndices.compactMap { images[$0] })
        )
    }

    private static func inclusiveCounts(for records: Records) throws -> [UInt64] {
        let maximumCount = min(UInt64(Int.max), 9_007_199_254_740_991)
        var counts = Array(repeating: UInt64(0), count: records.nodeCount)
        for index in counts.indices.reversed() {
            let node = try records.node(index)
            guard (0..<records.frameCount).contains(node.identity.frameID.rawValue),
                  node.exclusiveSampleCount <= maximumCount - counts[index] else {
                throw SentryHangMappedStorageError.invalidLayout
            }
            counts[index] += node.exclusiveSampleCount
            if case .node(let parent) = node.identity.parent {
                guard (0..<index).contains(parent.rawValue), counts[parent.rawValue] <= maximumCount - counts[index] else {
                    throw SentryHangMappedStorageError.invalidLayout
                }
                counts[parent.rawValue] += counts[index]
            }
        }
        return counts
    }

    private static func debugMeta(images: [SentryHangPersistence.Image]) -> SentryRelayWireFormat.EventPayloads.DebugMeta {
        .init(images: images.map { image in
            .init(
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
