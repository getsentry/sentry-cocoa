@_spi(Private) import SentrySwift
import Foundation
import Network
import zlib

/// A one-request-per-connection HTTP endpoint for the SDK's gzip envelope uploads.
final class LocalEnvelopeReceiver {
    struct Upload {
        let envelope: SentryEnvelope
        let attachmentHeaders: [AttachmentHeader]
    }

    struct AttachmentHeader {
        let filename: String?
        let type: String?
        let byteCount: Int
    }

    private enum ReceiverError: Error {
        case listenerTimedOut, missingPort, invalidRequest, invalidGzip, invalidEnvelope
    }

    private struct Request {
        static let headerEnd = Data("\r\n\r\n".utf8)
        static let maxHeaderSize = 16 * 1_024
        static let maxBodySize = 32 * 1_024 * 1_024

        let method: String
        let path: String
        let bodyLength: Int
        let isGzip: Bool
        let bodyStart: Int

        init(buffer: Data, headerEnd: Range<Int>) throws {
            let lines = String(decoding: buffer[..<headerEnd.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
            let requestLine = lines[0].split(separator: " ")
            guard requestLine.count == 3 else { throw ReceiverError.invalidRequest }
            method = String(requestLine[0])
            path = String(requestLine[1].prefix { $0 != "?" })
            let headers = lines.dropFirst().compactMap { line -> (String, String)? in
                let parts = line.split(separator: ":", maxSplits: 1)
                guard parts.count == 2 else { return nil }
                return (parts[0].lowercased(), parts[1].trimmingCharacters(in: .whitespaces))
            }
            let length = headers.first { $0.0 == "content-length" }.flatMap { Int($0.1) }
            guard let length, (0...Self.maxBodySize).contains(length) else { throw ReceiverError.invalidRequest }
            bodyLength = length
            isGzip = headers.first { $0.0 == "content-encoding" }?.1.lowercased() == "gzip"
            bodyStart = headerEnd.upperBound
        }
    }

    private final class Client {
        let connection: NWConnection
        var buffer = Data()
        var request: Request?

        init(connection: NWConnection) {
            self.connection = connection
        }
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "io.sentry.ui-test.envelope-receiver")
    private var startup: Result<UInt16, Error>?
    private var clients: [ObjectIdentifier: Client] = [:]
    private var uploads: [Upload] = []
    private var requests: [String] = []

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    func start(timeout: TimeInterval = 5) throws -> UInt16 {
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { [weak self] state in
            guard let self, self.startup == nil else { return }
            switch state {
            case .ready:
                self.startup = self.listener.port.map { .success($0.rawValue) } ?? .failure(ReceiverError.missingPort)
            case .failed(let error):
                self.startup = .failure(error)
            default:
                return
            }
            ready.signal()
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else {
                connection.cancel()
                return
            }
            let client = Client(connection: connection)
            self.clients[ObjectIdentifier(client)] = client
            connection.start(queue: self.queue)
            self.receive(client)
        }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + timeout) == .success else { throw ReceiverError.listenerTimedOut }
        return try queue.sync {
            guard let startup else { throw ReceiverError.missingPort }
            return try startup.get()
        }
    }

    func stop() {
        queue.sync {
            listener.newConnectionHandler = nil
            listener.cancel()
            for client in clients.values {
                client.connection.cancel()
            }
            clients.removeAll()
        }
    }

    var receivedUploads: [Upload] { queue.sync { uploads } }

    var diagnostics: String {
        queue.sync { requests.isEmpty ? "No HTTP requests received" : requests.joined(separator: ", ") }
    }

    private func receive(_ client: Client) {
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1_024) { [weak self, weak client] data, _, isComplete, error in
            guard let self, let client else { return }
            if let data { client.buffer.append(data) }
            do {
                if try self.processRequest(client) { return }
                if isComplete || error != nil {
                    self.requests.append("\(client.request?.path ?? "Unknown path"): incomplete request")
                    self.close(client)
                } else {
                    self.receive(client)
                }
            } catch {
                self.requests.append("\(client.request?.path ?? "Unknown path"): \(error)")
                self.respond(to: client, status: "400 Bad Request")
            }
        }
    }

    private func processRequest(_ client: Client) throws -> Bool {
        if client.request == nil {
            guard let headerEnd = client.buffer.range(of: Request.headerEnd) else {
                if client.buffer.count > Request.maxHeaderSize { throw ReceiverError.invalidRequest }
                return false
            }
            guard headerEnd.lowerBound <= Request.maxHeaderSize else { throw ReceiverError.invalidRequest }
            client.request = try Request(buffer: client.buffer, headerEnd: headerEnd)
        }
        guard let request = client.request else { return false }
        guard request.method == "POST", request.path == "/api/1/envelope/" else {
            requests.append("\(request.method) \(request.path): not an envelope route")
            respond(to: client, status: "404 Not Found")
            return true
        }
        let bodyEnd = request.bodyStart + request.bodyLength
        guard client.buffer.count >= bodyEnd else { return false }
        let body = Data(client.buffer[request.bodyStart..<bodyEnd])
        let decoded = try request.isGzip ? Self.gunzip(body) : body
        let upload = try Self.parseEnvelope(decoded)
        uploads.append(upload)
        let itemTypes = upload.envelope.items.map { $0.type() }.joined(separator: ", ")
        requests.append("\(request.path): [\(itemTypes)]")
        respond(to: client, status: "200 OK")
        return true
    }

    private func respond(to client: Client, status: String) {
        let response = Data("HTTP/1.1 \(status)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
        client.connection.send(content: response, completion: .contentProcessed { [weak self, weak client] _ in
            guard let self, let client else { return }
            self.close(client)
        })
    }

    private func close(_ client: Client) {
        client.connection.cancel()
        clients.removeValue(forKey: ObjectIdentifier(client))
    }

    private static func parseEnvelope(_ data: Data) throws -> Upload {
        let newline = UInt8(ascii: "\n")
        guard let envelope = SentrySerializationSwift.envelope(with: data),
              let envelopeHeaderEnd = data.firstIndex(of: newline) else { throw ReceiverError.invalidEnvelope }

        // The SDK exposes parsed item data but not item headers. Read the attachment metadata from
        // the wire, using the SDK's parsed byte counts to skip over potentially binary bodies.
        var headerStart = envelopeHeaderEnd + 1
        var attachmentHeaders: [AttachmentHeader] = []
        for item in envelope.items {
            guard headerStart < data.endIndex,
                  let headerEnd = data[headerStart...].firstIndex(of: newline) else { throw ReceiverError.invalidEnvelope }
            let length = item.data?.count ?? 0
            if item.type() == "attachment" {
                let header = try JSONSerialization.jsonObject(with: Data(data[headerStart..<headerEnd])) as? [String: Any]
                attachmentHeaders.append(AttachmentHeader(
                    filename: header?["filename"] as? String,
                    type: header?["attachment_type"] as? String,
                    byteCount: length
                ))
            }
            headerStart = headerEnd + 1 + length + 1
        }
        return Upload(envelope: envelope, attachmentHeaders: attachmentHeaders)
    }

    private static func gunzip(_ data: Data) throws -> Data {
        var stream = z_stream()
        // 16 + MAX_WBITS selects gzip framing and validates the trailer.
        guard inflateInit2_(&stream, 16 + MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw ReceiverError.invalidGzip
        }
        defer { inflateEnd(&stream) }
        return try data.withUnsafeBytes { input in
            stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress)
            stream.avail_in = UInt32(input.count)
            var output = Data()
            var chunk = [UInt8](repeating: 0, count: 64 * 1_024)
            let capacity = chunk.count
            while true {
                let result = chunk.withUnsafeMutableBufferPointer { buffer in
                    stream.next_out = buffer.baseAddress
                    stream.avail_out = UInt32(capacity)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                let length = capacity - Int(stream.avail_out)
                guard output.count + length <= Request.maxBodySize else { throw ReceiverError.invalidGzip }
                output.append(contentsOf: chunk.prefix(length))
                if result == Z_STREAM_END { return output }
                guard result == Z_OK else { throw ReceiverError.invalidGzip }
            }
        }
    }
}
