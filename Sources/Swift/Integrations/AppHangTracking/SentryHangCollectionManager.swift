import Foundation

/// Aggregates sampled thread stacks into bounded call trees for one hang, not a time-ordered profile.
/// Images and frames are shared across threads, but each thread has its own call paths. Repeated
/// observations reuse those records and increment only the count where the stack ended.
final class SentryHangCollectionManager {
    private typealias Records = SentryHangPersistence

    private struct State {
        var imageIDs: [Records.Image: Records.Image.ID]
        var frameIDs: [Records.Frame: Records.Frame.ID]
        var nodeIDs: [Records.Node.Identity: Records.Node.ID]
        var terminalError: Error?
    }

    private let backend: any SentryHangPersistenceBackend
    // The lock covers both the indexes and backend writes so observations cannot interleave.
    private let state: SentryMutex<State>

    init(backend: any SentryHangPersistenceBackend) {
        self.backend = backend
        // The backend owns the limits. Reserve enough index space for its records before sampling.
        let capacities = backend.recordCapacities
        self.state = SentryMutex(State(
            imageIDs: .init(minimumCapacity: capacities.images),
            frameIDs: .init(minimumCapacity: capacities.frames),
            nodeIDs: .init(minimumCapacity: capacities.nodes)
        ))
    }

    /// Records one thread's stack, ordered from the oldest caller to the sampled frame.
    /// A write failure stops the entire collection. Continuing with only known paths after a
    /// capacity limit would bias the sample counts toward paths seen before the limit.
    func recordStack(_ frames: [SentryHangPersistence.CapturedFrame], forThread threadID: UInt64) throws {
        let failure = state.withLock { [backend] state -> (error: Error, isFirstFailure: Bool)? in
            if let terminalError = state.terminalError {
                return (terminalError, false)
            }
            do {
                var parent = Records.Node.Parent.root(threadID: threadID)
                for capturedFrame in frames {
                    let imageID = try capturedFrame.image.map {
                        try Self.resolveID(for: $0, in: &state.imageIDs, append: backend.appendImage)
                    }
                    let frame = Records.Frame(instructionAddress: capturedFrame.instructionAddress, imageID: imageID)
                    let frameID = try Self.resolveID(for: frame, in: &state.frameIDs, append: backend.appendFrame)
                    let identity = Records.Node.Identity(parent: parent, frameID: frameID)
                    let nodeID = try Self.resolveID(for: identity, in: &state.nodeIDs, append: backend.appendNode)
                    parent = .node(nodeID)
                }
                // Publish the observation only after all of its records exist. A failed stack
                // can leave unused records behind, but must not increment any node's count.
                if case let .node(terminalNodeID) = parent {
                    try backend.recordSample(endingAt: terminalNodeID)
                }
                return nil
            } catch {
                state.terminalError = error
                return (error, true)
            }
        }
        if let failure {
            // SDK log sinks can call back into the SDK, so log after releasing the collection lock.
            if failure.isFirstFailure, (failure.error as? Records.WriteError) != .capacityExceeded {
                SentrySDKLog.error("Failed to persist hang stack: \(failure.error.localizedDescription)")
            }
            throw failure.error
        }
    }

    private static func resolveID<Record: Hashable, ID>(for record: Record, in index: inout [Record: ID], append: (Record) throws -> ID) rethrows -> ID {
        if let existingID = index[record] {
            return existingID
        }
        let newID = try append(record)
        index[record] = newID
        return newID
    }
}
