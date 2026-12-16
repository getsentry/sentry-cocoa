// swiftlint:disable missing_docs
#if hasFeature(CheckImplementationOnly)
@_implementationOnly import _SentryPrivate
#else
internal import _SentryPrivate
#endif
import Foundation

enum TelemetrySchedulerItemType {
    case log
    case metric
}

/// The SentryHttpTransport currently does rate limiting, offline caching, recording and sending client reports, etc.
/// We plan on making the Transport focused on sending envelopes mostly. The TelemetryScheduler should do
/// priority based offline caching, rate limiting, etc. but for now it only builds the envelopes for logs.
/// For more info see https://develop.sentry.dev/sdk/telemetry/telemetry-processor/#telemetry-scheduler
protocol TelemetryScheduler {
    func capture(data: Data, count: Int, telemetryType: TelemetrySchedulerItemType)
}

final class DefaultTelemetryScheduler: TelemetryScheduler {

    private enum EnvelopeContentType: String {
        case log = "application/vnd.sentry.items.log+json"
        case metric = "application/vnd.sentry.items.trace-metric+json"
    }

    private struct EnvelopeInfo {
        let itemType: String
        let contentType: EnvelopeContentType
    }

    private let transport: SentryTelemetryProcessorTransport

    init(transport: SentryTelemetryProcessorTransport) {
        self.transport = transport
    }

    func capture(data: Data, count: Int, telemetryType: TelemetrySchedulerItemType) {

        let envelopeInfo = getEnvelopeInfo(telemetryType: telemetryType)

        let envelopeItem = SentryEnvelopeItem(type: envelopeInfo.itemType, data: data, contentType: envelopeInfo.contentType.rawValue, itemCount: NSNumber(value: count))

        let envelope = SentryEnvelope(header: SentryEnvelopeHeader.empty(), items: [envelopeItem])

        transport.sendEnvelope(envelope: envelope)
    }

    private func getEnvelopeInfo(telemetryType: TelemetrySchedulerItemType) -> EnvelopeInfo {
        switch telemetryType {
            case .log: return EnvelopeInfo(itemType: SentryEnvelopeItemTypes.log, contentType: .log)
            case .metric: return EnvelopeInfo(itemType: SentryEnvelopeItemTypes.traceMetric, contentType: .metric)
        }
    }
}

// swiftlint:enable missing_docs
