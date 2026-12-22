@_spi(Private) import SentryTestUtils
@_spi(Private) @testable import Sentry
import XCTest

final class SentryDefaultTelemetryProcessorTransportTests: XCTestCase {

    func testSendEnvelope_whenCalled_shouldSendEnvelopeThroughTransportAdapter() throws {
        // -- Arrange --
        let transport = TestTransport()
        let transportAdapter = SentryTransportAdapter(transports: [transport], options: Options())
        let sut = SentryDefaultTelemetryProcessorTransport(transportAdapter: transportAdapter)
        let envelope = SentryEnvelope(id: SentryId(), items: [])

        // -- Act --
        sut.sendEnvelope(envelope: envelope)

        // -- Assert --
        XCTAssertEqual(transport.sentEnvelopes.count, 1)
        XCTAssertIdentical(try XCTUnwrap(transport.sentEnvelopes.first), envelope)
    }
}
