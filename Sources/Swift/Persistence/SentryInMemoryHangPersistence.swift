/// In-memory storage for one hang, intended as a fallback when disk-backed collection cannot
/// start. The same collection limits apply, but the data does not survive process termination.
/// The manager serializes access. Retain the arrays only after writes stop to avoid copying them
/// during sampling.
final class SentryInMemoryHangPersistence: SentryHangPersistenceBackend {
    private typealias Records = SentryHangPersistence

    let recordCapacities: SentryHangPersistence.RecordCapacities
    private(set) var images: [SentryHangPersistence.Image] = []
    private(set) var frames: [SentryHangPersistence.Frame] = []
    private(set) var nodes: [SentryHangPersistence.Node] = []
    private var remainingStringBytes: Int

    init(capacities: SentryHangPersistence.Capacities) {
        self.recordCapacities = capacities.records
        self.remainingStringBytes = capacities.stringBytes
        images.reserveCapacity(recordCapacities.images)
        frames.reserveCapacity(recordCapacities.frames)
        nodes.reserveCapacity(recordCapacities.nodes)
    }

    func appendImage(_ image: SentryHangPersistence.Image) throws -> SentryHangPersistence.Image.ID {
        // Charge paths against the string-byte budget even though this backend stores Strings directly.
        let pathByteCount = image.path.utf8.count
        guard images.count < recordCapacities.images, pathByteCount <= remainingStringBytes else {
            throw Records.WriteError.capacityExceeded
        }
        let imageID = Records.Image.ID(rawValue: images.count)
        remainingStringBytes -= pathByteCount
        images.append(image)
        return imageID
    }

    func appendFrame(_ frame: SentryHangPersistence.Frame) throws -> SentryHangPersistence.Frame.ID {
        guard frames.count < recordCapacities.frames else {
            throw Records.WriteError.capacityExceeded
        }
        let frameID = Records.Frame.ID(rawValue: frames.count)
        frames.append(frame)
        return frameID
    }

    func appendNode(_ identity: SentryHangPersistence.Node.Identity) throws -> SentryHangPersistence.Node.ID {
        guard nodes.count < recordCapacities.nodes else {
            throw Records.WriteError.capacityExceeded
        }
        let nodeID = Records.Node.ID(rawValue: nodes.count)
        nodes.append(.init(identity: identity))
        return nodeID
    }

    func recordSample(endingAt terminalNodeID: SentryHangPersistence.Node.ID) throws {
        let (nextCount, overflowed) = nodes[terminalNodeID.rawValue].exclusiveSampleCount.addingReportingOverflow(1)
        guard !overflowed else {
            throw Records.WriteError.capacityExceeded
        }
        nodes[terminalNodeID.rawValue].exclusiveSampleCount = nextCount
    }
}
