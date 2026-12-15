import Foundation

extension LocalEnvelopeReceiver {
    struct Event: Decodable, Sendable {
        struct Object: Decodable, Sendable {}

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
            case eventId, timestamp, platform, environment, level, title, message, stacktrace, threads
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
