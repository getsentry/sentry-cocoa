import Foundation

extension SentryHangPersistence {
    /// Separate limits on record tables and UTF-8 string bytes. They bound collection storage,
    /// not the size of the serialized flame graph attachment.
    struct Capacities {
        let records: RecordCapacities
        let stringBytes: Int

        init(images: Int, frames: Int, nodes: Int, stringBytes: Int) {
            self.records = .init(images: images, frames: frames, nodes: nodes)
            self.stringBytes = stringBytes
        }
    }

    struct RecordCapacities {
        let images: Int
        let frames: Int
        let nodes: Int
    }

    enum WriteError: Error {
        case capacityExceeded
        case invalidRunID
    }

    /// A reportable observation and the original run's profiling and crash-handling context.
    struct Episode {
        let episode: SentryAppHangEpisode
        let runId: SentryCurrentRun.ID
        let crashHandlerEnabled: Bool
        let profilingStartedAt: Date?
        let profilingEndedAt: Date?
        /// A later launch inferred termination while the last observed outcome was ongoing.
        var isInferredFatal = false
    }

    /// Describes where a binary was loaded in the process that produced the samples, so a later
    /// run can symbolicate the original addresses rather than using its own loaded images.
    struct Image: Hashable {
        typealias ID = SentryIdentifier<Image, Int>

        let path: String
        let debugUUID: UUID?
        let loadAddress: UInt64
        let size: UInt64
        let preferredLoadAddress: UInt64?
        /// Classification from the sampled process, independent of the next launch's options.
        var inApp: Bool?
    }

    /// A frame in the original process's address space, before image IDs are assigned.
    struct CapturedFrame {
        let instructionAddress: UInt64
        let image: Image?
    }

    struct Frame: Hashable {
        typealias ID = SentryIdentifier<Frame, Int>

        let instructionAddress: UInt64
        /// A missing image is valid and does not invalidate the captured address.
        let imageID: Image.ID?
    }

    struct Node {
        typealias ID = SentryIdentifier<Node, Int>

        enum Parent: Hashable {
            // Roots identify their source thread. Descendants inherit that ownership through their parent.
            case root(threadID: UInt64)
            case node(ID)
        }

        /// The same frame can occur in multiple call paths, including recursion within one thread.
        struct Identity: Hashable {
            let parent: Parent
            let frameID: Frame.ID
        }

        let identity: Identity
        /// Counts stacks ending here. The inclusive count also needs the counts of all descendants.
        var exclusiveSampleCount: UInt64 = 0
    }
}
