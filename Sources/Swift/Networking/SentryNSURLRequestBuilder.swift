// swiftlint:disable missing_docs
@_spi(Private) @objc public class SentryNSURLRequestBuilder: NSObject {
    
    enum Error: Swift.Error {
        case serializeError
    }
    
    @objc public func createEnvelopeRequest(_ envelope: SentryEnvelope, dsn: SentryDsn) throws -> URLRequest {
        let data = SentrySerializationSwift.data(with: envelope)
        guard let data else {
            SentrySDKLog.error("Envelope cannot be converted to data")
            throw Error.serializeError
        }
        return try SentryURLRequestFactory.envelopeRequest(with: dsn, data: data, compressBody: shouldCompress(envelope))
    }
    
    @objc public func createEnvelopeRequest(_ envelope: SentryEnvelope, url: URL) throws -> URLRequest {
        let data = SentrySerializationSwift.data(with: envelope)
        guard let data else {
            SentrySDKLog.error("Envelope cannot be converted to data")
            throw Error.serializeError
        }
        return try SentryURLRequestFactory.envelopeRequest(with: url, data: data, authHeader: nil, compressBody: shouldCompress(envelope))
    }

    /// The video codec already compressed the replay video, which makes up almost all of a replay
    /// envelope. Compressing it again costs CPU time and energy for a body that is about 1% smaller.
    private func shouldCompress(_ envelope: SentryEnvelope) -> Bool {
        return !envelope.items.contains { $0.header.type == SentryEnvelopeItemTypes.replayVideo }
    }
}
// swiftlint:enable missing_docs
