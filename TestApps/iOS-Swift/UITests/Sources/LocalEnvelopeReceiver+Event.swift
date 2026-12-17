@testable import SentrySwift
import Foundation

private typealias FlameGraph = SentryRelayWireFormat.Attachments.FlameGraph
private typealias ProfileFrame = SentryRelayWireFormat.Profiling.V2.Frame
private typealias DebugMeta = SentryRelayWireFormat.EventPayloads.DebugMeta

extension FlameGraph: @retroactive Decodable {
    public init(from decoder: Decoder) throws {
        let wire = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            frames: try wire.decode([ProfileFrame].self, forKey: .frames),
            nodes: try wire.decode([Node].self, forKey: .nodes),
            trees: try wire.decode([Tree].self, forKey: .trees),
            debugMeta: try wire.decode(DebugMeta.self, forKey: .debugMeta)
        )
        guard try wire.decode(String.self, forKey: .version) == version else {
            throw DecodingError.dataCorruptedError(forKey: .version, in: wire, debugDescription: "Unexpected flame graph version")
        }
        guard try wire.decode(String.self, forKey: .platform) == platform else {
            throw DecodingError.dataCorruptedError(forKey: .platform, in: wire, debugDescription: "Unexpected flame graph platform")
        }
    }

    var attributedSampleCount: Int? {
        guard let main = trees.first(where: { $0.threadAttributed == true }) else { return nil }
        var samples = 0
        for root in main.roots {
            guard nodes.indices.contains(root.value) else { return nil }
            let (total, overflowed) = samples.addingReportingOverflow(nodes[root.value].sampleCount)
            guard !overflowed else { return nil }
            samples = total
        }
        return samples
    }
}

extension FlameGraph.Tree: @retroactive Decodable {
    public init(from decoder: Decoder) throws {
        let wire = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            roots: try wire.decode([FlameGraph.Node.Index].self, forKey: .roots),
            threadAttributed: try wire.decodeIfPresent(Bool.self, forKey: .threadAttributed)
        )
    }
}

extension FlameGraph.Node: @retroactive Decodable {
    public init(from decoder: Decoder) throws {
        let wire = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            frameID: try wire.decode(FlameGraph.FrameIndex.self, forKey: .frameID),
            sampleCount: try wire.decode(Int.self, forKey: .sampleCount),
            children: try wire.decodeIfPresent([Self.Index].self, forKey: .children)
        )
    }
}

extension ProfileFrame: @retroactive Decodable {
    public init(from decoder: Decoder) throws {
        let wire = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            instructionAddress: try wire.decode(String.self, forKey: .instructionAddress),
            package: try wire.decodeIfPresent(String.self, forKey: .package),
            inApp: try wire.decodeIfPresent(Bool.self, forKey: .inApp)
        )
    }
}

extension DebugMeta: @retroactive Decodable {
    private enum DecodeKeys: String, CodingKey { case images }

    public init(from decoder: Decoder) throws {
        let wire = try decoder.container(keyedBy: DecodeKeys.self)
        self.init(images: try wire.decode([Image].self, forKey: .images))
    }
}

extension DebugMeta.Image: @retroactive Decodable {
    public init(from decoder: Decoder) throws {
        let wire = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            type: try wire.decodeIfPresent(String.self, forKey: .type),
            debugID: try wire.decodeIfPresent(String.self, forKey: .debugID),
            codeFile: try wire.decodeIfPresent(String.self, forKey: .codeFile),
            imageAddress: try wire.decodeIfPresent(String.self, forKey: .imageAddress),
            imageSize: try wire.decodeIfPresent(UInt64.self, forKey: .imageSize),
            imageVmAddress: try wire.decodeIfPresent(String.self, forKey: .imageVmAddress)
        )
    }
}

extension LocalEnvelopeReceiver {
    struct Event: Decodable, Sendable {
        struct Object: Decodable, Sendable {}

        struct Contexts: Decodable, Sendable {
            struct Hang: Decodable, Sendable {
                let runLoopIterationStartedAt: Date
                let profilingStartedAt: Date?
                let profilingEndedAt: Date?
                let foregroundObservationEndedAt: Date?
                let hangRecoveryObservedAt: Date?
            }

            let appHang: Hang?
        }

        struct Exception: Decodable, Sendable {
            let type: String?
            let value: String?
            let threadId: UInt64?
            let stacktrace: Object?
            let mechanism: Mechanism?
        }

        struct Mechanism: Decodable, Sendable {
            struct Details: Decodable, Sendable {
                let appHangDuration: TimeInterval?
            }

            let type: String?
            let handled: Bool?
            let synthetic: Bool?
            let data: Details?
        }

        private struct ExceptionValues: Decodable, Sendable {
            let values: [Exception]
        }

        private enum CodingKeys: String, CodingKey {
            case eventId, timestamp, platform, environment, level, title, message, stacktrace, threads, contexts
            case exceptionValues = "exception"
        }

        let eventId: String?
        let timestamp: Date?
        let platform: String?
        let environment: String?
        let level: String?
        let title: String?
        let message: Object?
        let stacktrace: Object?
        let threads: Object?
        let contexts: Contexts?
        private let exceptionValues: ExceptionValues?

        private(set) var envelopeEventId: String?
        private(set) var attachments: [AttachmentHeader] = []
        var exceptions: [Exception] { exceptionValues?.values ?? [] }
        var exception: Exception? { exceptions.first }
        var mechanism: String? { exception?.mechanism?.type }

        init(data: Data, envelopeEventId: String?, attachments: [AttachmentHeader]) throws {
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            decoder.dateDecodingStrategy = .secondsSince1970
            self = try decoder.decode(Self.self, from: data)
            self.envelopeEventId = envelopeEventId
            self.attachments = attachments
        }
    }
}
