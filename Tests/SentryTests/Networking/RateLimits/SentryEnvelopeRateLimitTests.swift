@_spi(Private) import SentryTestUtils
@_spi(Private) @testable import Sentry
import XCTest

class SentryEnvelopeRateLimitTests: XCTestCase {
    
    private var rateLimits = TestRateLimits()
// swiftlint:disable weak_delegate
// Swiftlint automatically changes this to a weak reference,
// but we need a strong reference to make the test work.
    private var delegate: TestEnvelopeRateLimitDelegate!
// swiftlint:enable weak_delegate
    private lazy var sut = EnvelopeRateLimit(rateLimits: rateLimits)
    
    override func setUp() {
        super.setUp()
        rateLimits = TestRateLimits()
        delegate = TestEnvelopeRateLimitDelegate()
        sut = EnvelopeRateLimit(rateLimits: rateLimits)
        sut.setDelegate(delegate)
    }
    
    func testNoLimitsActive() {
        let envelope = getEnvelope()
        
        let actual = sut.removeRateLimitedItems(envelope)
        
        XCTAssertEqual(envelope, actual)
    }
    
    func testLimitForErrorActive() {
        rateLimits.rateLimits = [SentryDataCategory.error]
        
        let envelope = getEnvelope()
        let actual = sut.removeRateLimitedItems(envelope)
        
        XCTAssertEqual(3, actual.items.count)
        for item in actual.items {
            XCTAssertEqual(SentryEnvelopeItemTypes.session, item.header.type)
        }
        XCTAssertEqual(envelope.header, actual.header)
        
        XCTAssertEqual(3, delegate.envelopeItemsDropped.count)
        let expected = [SentryDataCategory.error, SentryDataCategory.error, SentryDataCategory.error]
        XCTAssertEqual(expected, delegate.envelopeItemsDropped.invocations)
    }
    
    func testLimitForSessionActive() {
        rateLimits.rateLimits = [SentryDataCategory.session]
        
        let envelope = getEnvelope()
        let actual = sut.removeRateLimitedItems(envelope)
        
        XCTAssertEqual(3, actual.items.count)
        for item in actual.items {
            XCTAssertEqual(SentryEnvelopeItemTypes.event, item.header.type)
        }
        XCTAssertEqual(envelope.header, actual.header)
        
        XCTAssertEqual(3, delegate.envelopeItemsDropped.count)
        let expected = [SentryDataCategory.session, SentryDataCategory.session, SentryDataCategory.session]
        XCTAssertEqual(expected, delegate.envelopeItemsDropped.invocations)
    }
    
    func testLimitForCustomType() {
        rateLimits.rateLimits = [SentryDataCategory.default]
        var envelopeItems = [SentryEnvelopeItem]()
        envelopeItems.append(SentryEnvelopeItem(event: Event()))
        
        let envelopeHeader = SentryEnvelopeItemHeader(type: "customType", length: 10)
        envelopeItems.append(SentryEnvelopeItem(header: envelopeHeader, data: Data()))
        envelopeItems.append(SentryEnvelopeItem(header: envelopeHeader, data: Data()))
        
        let envelope = SentryEnvelope(id: SentryId(), items: envelopeItems)
        
        let actual = sut.removeRateLimitedItems(envelope)
        
        XCTAssertEqual(1, actual.items.count)
        XCTAssertEqual(SentryEnvelopeItemTypes.event, try XCTUnwrap(actual.items.first).header.type)
    }
    
    func testRemoveRateLimitedItems_whenLogByteLimitActive_shouldDropLogItems() throws {
        // -- Arrange --
        rateLimits.rateLimits = [SentryDataCategory.logByte]
        let envelope = getTelemetryEnvelope()

        // -- Act --
        let actual = sut.removeRateLimitedItems(envelope)

        // -- Assert --
        XCTAssertEqual(
            [SentryEnvelopeItemTypes.event, SentryEnvelopeItemTypes.traceMetric],
            actual.items.map { $0.header.type }
        )
        // The dropped item is reported with the count category, as the transport records the
        // byte outcome on its own.
        XCTAssertEqual([SentryDataCategory.logItem], delegate.envelopeItemsDropped.invocations)
        XCTAssertEqual(
            [SentryEnvelopeItemTypes.log],
            delegate.droppedItems.invocations.map { $0.header.type }
        )
    }

    func testRemoveRateLimitedItems_whenTraceMetricByteLimitActive_shouldDropTraceMetricItems() throws {
        // -- Arrange --
        rateLimits.rateLimits = [SentryDataCategory.traceMetricByte]
        let envelope = getTelemetryEnvelope()

        // -- Act --
        let actual = sut.removeRateLimitedItems(envelope)

        // -- Assert --
        XCTAssertEqual(
            [SentryEnvelopeItemTypes.event, SentryEnvelopeItemTypes.log],
            actual.items.map { $0.header.type }
        )
        XCTAssertEqual([SentryDataCategory.traceMetric], delegate.envelopeItemsDropped.invocations)
        XCTAssertEqual(
            [SentryEnvelopeItemTypes.traceMetric],
            delegate.droppedItems.invocations.map { $0.header.type }
        )
    }

    func testRemoveRateLimitedItems_whenLogItemAndLogByteLimitsActive_shouldDropLogItemOnce() throws {
        // -- Arrange --
        rateLimits.rateLimits = [SentryDataCategory.logItem, SentryDataCategory.logByte]
        let envelope = getTelemetryEnvelope()

        // -- Act --
        let actual = sut.removeRateLimitedItems(envelope)

        // -- Assert --
        XCTAssertEqual(
            [SentryEnvelopeItemTypes.event, SentryEnvelopeItemTypes.traceMetric],
            actual.items.map { $0.header.type }
        )
        XCTAssertEqual([SentryDataCategory.logItem], delegate.envelopeItemsDropped.invocations)
    }

    private func getTelemetryEnvelope() -> SentryEnvelope {
        let logItem = SentryEnvelopeItem(
            type: SentryEnvelopeItemTypes.log,
            data: Data("{}".utf8),
            contentType: "application/vnd.sentry.items.log+json",
            itemCount: 1
        )
        let metricItem = SentryEnvelopeItem(
            type: SentryEnvelopeItemTypes.traceMetric,
            data: Data("{}".utf8),
            contentType: "application/vnd.sentry.items.trace-metric+json",
            itemCount: 1
        )
        return SentryEnvelope(id: SentryId(), items: [SentryEnvelopeItem(event: Event()), logItem, metricItem])
    }

    private func getEnvelope() -> SentryEnvelope {
        var envelopeItems = [SentryEnvelopeItem]()
        for _ in 0...2 {
            let event = Event()
            envelopeItems.append(SentryEnvelopeItem(event: event))
        }
        
        for _ in 0...2 {
            let session = SentrySession(releaseName: "", distinctId: "some-id")
            envelopeItems.append(SentryEnvelopeItem(session: session))
        }
        
        return SentryEnvelope(id: SentryId(), items: envelopeItems)
    }
    
}
