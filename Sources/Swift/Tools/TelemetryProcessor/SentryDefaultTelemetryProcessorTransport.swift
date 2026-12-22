// swiftlint:disable missing_docs
import Foundation

/// Default implementation of `SentryTelemetryProcessorTransport` that sends telemetry envelopes
/// through the transport layer.
@objc @_spi(Private) public final class SentryDefaultTelemetryProcessorTransport: NSObject, SentryTelemetryProcessorTransport {
    private let transportAdapter: SentryTransportAdapter

    @objc public init(transportAdapter: SentryTransportAdapter) {
        self.transportAdapter = transportAdapter
        super.init()
    }

    public func sendEnvelope(envelope: SentryEnvelope) {
        transportAdapter.send(envelope: envelope)
    }
}
// swiftlint:enable missing_docs
