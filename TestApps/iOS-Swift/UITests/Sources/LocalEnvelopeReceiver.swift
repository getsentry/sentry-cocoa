@_spi(Private) @testable import SentrySwift
import Foundation
import Network
import zlib

/// A one-request-per-connection HTTP endpoint for the SDK's gzip envelope uploads.
actor LocalEnvelopeReceiver {
    private struct Upload {
        let envelope: SentryEnvelope
        let attachmentHeaders: [AttachmentHeader]
    }

    struct AttachmentHeader: Sendable {
        let filename: String?
        let type: String?
        let contentType: String?
        let byteCount: Int
        let attributedSampleCount: Int?
    }

    struct Session: Sendable {
        let status: String
        let abnormalMechanism: String?
    }

    private enum ReceiverError: Error {
        case listenerTimedOut, missingPort, incompleteRequest, invalidRequest, invalidGzip, invalidEnvelope
    }

    struct EventTimeout: LocalizedError {
        let diagnostics: String

        var errorDescription: String? { "Timed out waiting for a matching event. Received: \(diagnostics)" }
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
        var isEnvelopeUpload: Bool { method == "POST" && path == "/api/1/envelope/" }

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

    private struct EventWaiter {
        let id: UUID
        let matches: @Sendable (Event) -> Bool
        let continuation: CheckedContinuation<Event, Error>
    }

    private let listener: NWListener
    private var startup: CheckedContinuation<UInt16, Error>?
    private var isStopped = false
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var events: [Event] = []
    private(set) var sessions: [Session] = []
    private var waiters: [EventWaiter] = []
    private var requests: [String] = []

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    func start(timeout: TimeInterval = 5) async throws -> UInt16 {
        let timeoutTask = Task { [weak self] in
            try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            await self?.finishStartup(with: .failure(ReceiverError.listenerTimedOut))
        }
        defer {
            timeoutTask.cancel()
            listener.stateUpdateHandler = nil
        }
        return try await withCheckedThrowingContinuation { continuation in
            startup = continuation
            listener.stateUpdateHandler = { [weak self] state in
                Task { await self?.handleListenerState(state) }
            }
            listener.newConnectionHandler = { [weak self] connection in
                Task {
                    guard let self else {
                        connection.cancel()
                        return
                    }
                    await self.serve(connection)
                }
            }
            // Network.framework delivers callbacks on a queue, but the actor owns all receiver state.
            listener.start(queue: .global(qos: .utility))
        }
    }

    private func handleListenerState(_ state: NWListener.State) {
        switch state {
        case .ready:
            finishStartup(with: listener.port.map { .success($0.rawValue) } ?? .failure(ReceiverError.missingPort))
        case .failed(let error):
            finishStartup(with: .failure(error))
        case .cancelled:
            finishStartup(with: .failure(CancellationError()))
        default:
            break
        }
    }

    private func finishStartup(with result: Result<UInt16, Error>) {
        let continuation = startup
        startup = nil
        continuation?.resume(with: result)
    }

    func stop() {
        isStopped = true
        listener.newConnectionHandler = nil
        listener.cancel()
        finishStartup(with: .failure(CancellationError()))
        for connection in connections.values { connection.cancel() }
        connections.removeAll()
        for waiter in waiters { waiter.continuation.resume(throwing: CancellationError()) }
        waiters.removeAll()
    }

    /// Consumes the earliest matching event, including uploads that arrived before the wait began.
    func awaitEvent(timeout: TimeInterval, where matches: @escaping @Sendable (Event) -> Bool) async throws -> Event {
        try Task.checkCancellation()
        guard !isStopped else { throw CancellationError() }
        if let index = events.firstIndex(where: matches) {
            return events.remove(at: index)
        }
        let id = UUID()
        let timeoutTask = Task { [weak self] in
            try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            await self?.timeOutWaiter(id)
        }
        defer { timeoutTask.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiters.append(EventWaiter(id: id, matches: matches, continuation: continuation))
            }
        } onCancel: {
            Task { await self.failWaiter(id, with: CancellationError()) }
        }
    }

    private func timeOutWaiter(_ id: UUID) {
        let diagnostics = requests.isEmpty ? "No HTTP requests received" : requests.joined(separator: ", ")
        failWaiter(id, with: EventTimeout(diagnostics: diagnostics))
    }

    private func failWaiter(_ id: UUID, with error: Error) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).continuation.resume(throwing: error)
    }

    private func publish(_ event: Event) {
        if let index = waiters.firstIndex(where: { $0.matches(event) }) {
            waiters.remove(at: index).continuation.resume(returning: event)
        } else {
            events.append(event)
        }
    }

    private func serve(_ connection: NWConnection) async {
        guard !isStopped else {
            connection.cancel()
            return
        }
        let id = ObjectIdentifier(connection)
        connections[id] = connection
        defer {
            connection.cancel()
            connections.removeValue(forKey: id)
        }
        connection.start(queue: .global(qos: .utility))
        var buffer = Data()
        var request: Request?
        do {
            while !isStopped {
                let (data, isComplete) = try await receive(from: connection)
                guard !isStopped else { return }
                if let data { buffer.append(data) }
                request = try request ?? Self.parseRequest(in: buffer)
                if let request {
                    if !request.isEnvelopeUpload {
                        requests.append("\(request.method) \(request.path): not an envelope route")
                        await respond(to: connection, status: "404 Not Found")
                        return
                    }
                    let bodyEnd = request.bodyStart + request.bodyLength
                    if buffer.count >= bodyEnd {
                        let body = Data(buffer[request.bodyStart..<bodyEnd])
                        try record(body, for: request)
                        await respond(to: connection, status: "200 OK")
                        return
                    }
                }
                if isComplete { throw ReceiverError.incompleteRequest }
            }
        } catch {
            guard !isStopped else { return }
            requests.append("\(request?.path ?? "Unknown path"): \(error)")
            await respond(to: connection, status: "400 Bad Request")
        }
    }

    private static func parseRequest(in buffer: Data) throws -> Request? {
        guard let headerEnd = buffer.range(of: Request.headerEnd) else {
            if buffer.count > Request.maxHeaderSize { throw ReceiverError.invalidRequest }
            return nil
        }
        guard headerEnd.lowerBound <= Request.maxHeaderSize else { throw ReceiverError.invalidRequest }
        return try Request(buffer: buffer, headerEnd: headerEnd)
    }

    private func record(_ body: Data, for request: Request) throws {
        let decoded = try request.isGzip ? Self.gunzip(body) : body
        let upload = try Self.parseEnvelope(decoded)
        let itemTypes = upload.envelope.items.map { $0.type() }.joined(separator: ", ")
        requests.append("\(request.path): [\(itemTypes)]")
        Self.decodeEvents(in: upload).forEach { publish($0) }
        for item in upload.envelope.items where item.type() == "session" {
            if let data = item.data, let session = SentrySerializationSwift.session(with: data) {
                sessions.append(Session(status: session.status.rawValue, abnormalMechanism: session.abnormalMechanism))
            }
        }
    }

    private func receive(from connection: NWConnection) async throws -> (Data?, Bool) {
        try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1_024) { data, _, isComplete, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: (data, isComplete))
                }
            }
        }
    }

    private func respond(to connection: NWConnection, status: String) async {
        let response = Data("HTTP/1.1 \(status)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
        await withCheckedContinuation { continuation in
            connection.send(content: response, completion: .contentProcessed { _ in continuation.resume() })
        }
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
                let type = header?["attachment_type"] as? String
                let attributedSampleCount: Int?
                if type == "event.flamegraph", let data = item.data {
                    let graph = try JSONDecoder().decode(SentryRelayWireFormat.Attachments.FlameGraph.self, from: data)
                    attributedSampleCount = graph.attributedSampleCount
                } else {
                    attributedSampleCount = nil
                }
                attachmentHeaders.append(AttachmentHeader(
                    filename: header?["filename"] as? String,
                    type: type,
                    contentType: header?["content_type"] as? String,
                    byteCount: length,
                    attributedSampleCount: attributedSampleCount
                ))
            }
            headerStart = headerEnd + 1 + length + 1
        }
        return Upload(envelope: envelope, attachmentHeaders: attachmentHeaders)
    }

    private static func decodeEvents(in upload: Upload) -> [Event] {
        let eventId = upload.envelope.header.eventId?.sentryIdString
        return upload.envelope.items.compactMap { item in
            guard item.type() == "event", let data = item.data else { return nil }
            return try? Event(data: data, envelopeEventId: eventId, attachments: upload.attachmentHeaders)
        }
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
