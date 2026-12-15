@_spi(Private) import SentryTestUtils
#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import _SentryPrivate
import XCTest

class SentryTransportAdapterTests: XCTestCase {
    
    private class Fixture {

        let transport1 = TestTransport()
        let transport2 = TestTransport()
        let options = Options()
        let faultyAttachment = Attachment(path: "")
        let attachment = Attachment(data: Data(), filename: "test.txt")
        
        var sut: SentryTransportAdapter {
            return SentryTransportAdapter(transports: [transport1, transport2], options: options)
        }
    }

    private var fixture: Fixture!
    private var sut: SentryTransportAdapter!

    override func setUp() {
        super.setUp()
        
        SentryDependencyContainer.sharedInstance().dateProvider = TestCurrentDateProvider()
        
        fixture = Fixture()
        sut = fixture.sut
    }
    
    override func tearDown() {
        super.tearDown()
        // swiftlint:disable:next avoid_clear_test_state - just disabled to allow adding the SwiftLint rule. Please double check if you can remove this when touching this.
        clearTestState()
    }
    
    func testSendEventWithSession_SendsCorrectEnvelope() throws {
        let session = SentrySession(releaseName: "1.0.1", distinctId: "some-id")
        let event = TestData.event
        sut.send(event, session: session, attachments: [fixture.attachment])
        
        let expectedEnvelope = SentryEnvelope(id: event.eventId, items: [
            SentryEnvelopeItem(event: event),
            SentryEnvelopeItem(attachment: fixture.attachment, maxAttachmentSize: fixture.options.maxAttachmentSize)!,
            SentryEnvelopeItem(session: session)
        ])
        
        try assertSentEnvelope(expected: expectedEnvelope)
    }

    func testSendFaultyAttachment_FaultyAttachmentGetsDropped() throws {
        let event = TestData.event
        sut.send(event: event, traceContext: nil, attachments: [fixture.faultyAttachment, fixture.attachment])
        
        let expectedEnvelope = SentryEnvelope(id: event.eventId, items: [
            SentryEnvelopeItem(event: event),
            SentryEnvelopeItem(attachment: fixture.attachment, maxAttachmentSize: fixture.options.maxAttachmentSize)!
        ])
        
        try assertSentEnvelope(expected: expectedEnvelope)
    }
    
    func testSendEvent_whenEventIsFatal_shouldMarkEnvelopeAsHighPriority() throws {
        // -- Arrange --
        let event = Event(level: .fatal)
        event.isFatalEvent = true

        // -- Act --
        sut.send(event: event, traceContext: nil, attachments: [])

        // -- Assert --
        let envelope = try XCTUnwrap(fixture.transport1.sentEnvelopes.first)
        XCTAssertTrue(envelope.isHighPriority)
    }

    func testSendEventWithSession_whenEventIsFatal_shouldMarkEnvelopeAsHighPriority() throws {
        // -- Arrange --
        let event = Event(level: .fatal)
        event.isFatalEvent = true
        let session = SentrySession(releaseName: "1.0.1", distinctId: "some-id")

        // -- Act --
        sut.send(event, session: session, attachments: [])

        // -- Assert --
        let envelope = try XCTUnwrap(fixture.transport1.sentEnvelopes.first)
        XCTAssertTrue(envelope.isHighPriority)
    }

    func testSendEvent_whenNonFatalEventIsHighPriority_shouldMarkEnvelopeAsHighPriority() throws {
        // -- Arrange --
        // For example, a MetricKit crash diagnostic, which isn't marked as fatal.
        let event = Event(level: .error)
        event.isHighPriority = true

        // -- Act --
        sut.send(event: event, traceContext: nil, attachments: [])

        // -- Assert --
        let envelope = try XCTUnwrap(fixture.transport1.sentEnvelopes.first)
        XCTAssertTrue(envelope.isHighPriority)
    }

    func testSendEvent_whenEventIsNotFatal_shouldNotMarkEnvelopeAsHighPriority() throws {
        // -- Arrange --
        let event = Event(level: .error)

        // -- Act --
        sut.send(event: event, traceContext: nil, attachments: [])

        // -- Assert --
        let envelope = try XCTUnwrap(fixture.transport1.sentEnvelopes.first)
        XCTAssertFalse(envelope.isHighPriority)
    }

    func testFlushHighPriorityEnvelopes_whenTransportDoesNotImplementIt_shouldFallBackToFlush() {
        // -- Act --
        sut.flushHighPriorityEnvelopes(3.5)

        // -- Assert --
        XCTAssertEqual(fixture.transport1.flushInvocations.invocations, [3.5])
        XCTAssertEqual(fixture.transport2.flushInvocations.invocations, [3.5])
    }

    func testStoreEvent_StoresCorrectEnvelope() throws {
        let event = TestData.event
        sut.store(event, traceContext: nil)
        
        let expectedEnvelope = SentryEnvelope(id: event.eventId, items: [
            SentryEnvelopeItem(event: event)
        ])
        
        try assertStoredEnvelope(expected: expectedEnvelope)
    }
    
    private func assertStoredEnvelope(expected: SentryEnvelope) throws {
        XCTAssertEqual(self.fixture.transport1.storedEnvelopes.count, 1)
        XCTAssertEqual(self.fixture.transport2.storedEnvelopes.count, 1)
        
        let actual = try XCTUnwrap(fixture.transport1.storedEnvelopes.first)
        try EnvelopeUtils.assertEnvelope(expected: expected, actual: actual)
    }
    
    private func assertSentEnvelope(expected: SentryEnvelope) throws {
        XCTAssertEqual(self.fixture.transport1.sentEnvelopes.count, 1)
        XCTAssertEqual(self.fixture.transport2.sentEnvelopes.count, 1)
        
        let actual = try XCTUnwrap(fixture.transport1.sentEnvelopes.first)
        
        try EnvelopeUtils.assertEnvelope(expected: expected, actual: actual)
    }
}

enum EnvelopeUtils {
    static func assertEnvelope(expected: SentryEnvelope, actual: SentryEnvelope) throws {
        XCTAssertEqual(expected.header.eventId, actual.header.eventId)
        XCTAssertEqual(expected.header.sdkInfo, actual.header.sdkInfo)
        XCTAssertEqual(expected.items.count, actual.items.count)
        
        try expected.items.forEach { expectedItem in
            let expectedHeader = expectedItem.header
            let containsHeader = actual.items.contains { _ in
                expectedHeader.type == expectedItem.header.type &&
                expectedHeader.contentType == expectedItem.header.contentType
            }

            XCTAssertTrue(containsHeader, "Envelope doesn't contain item with type:\(expectedHeader.type).")

            let expectedData = try XCTUnwrap(expectedItem.data)
            let jsonExpected: NSDictionary? = if !expectedData.isEmpty {
                try JSONSerialization.jsonObject(with: expectedData) as? NSDictionary
            } else {
                nil
            }
            let containsData = try actual.items.contains { actualItem in
                // JSON cannot compare the raw Data because the keys are not guaranteed to be in the same order.
                if let jsonExpected {
                    let actualData = try XCTUnwrap(actualItem.data)
                    if !actualData.isEmpty {
                        let jsonActual = try JSONSerialization.jsonObject(with: actualData) as? NSDictionary
                        return jsonExpected == jsonActual
                    }
                    return false
                } else {
                    return actualItem.data == expectedItem.data
                }
            }

            XCTAssertTrue(containsData, "Envelope data with type:\(expectedHeader.type) doesn't match.")
        }
    }
}
