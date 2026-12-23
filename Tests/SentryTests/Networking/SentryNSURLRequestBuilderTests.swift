@_spi(Private) @testable import Sentry
import SentryTestUtils
import XCTest

class SentryNSURLRequestBuilderTests: XCTestCase {
    
    func testCreateEnvelopeRequestWithDsn() throws {
        let sut = getSut()
        
        let envelope = givenEnvelope()
        let dsn = try givenDsn()
        
        let request = try sut.createEnvelopeRequest(envelope, dsn: dsn)
        XCTAssertNotNil(request)
    }
    
    func testCreateEnvelopeRequestWithUrl() throws {
        let sut = getSut()
        
        let envelope = givenEnvelope()
        let url = try givenUrl()
        
        let request = try sut.createEnvelopeRequest(envelope, url: url)
        XCTAssertNotNil(request)
    }
    
    func testCreateEnvelopeRequestWithDsn_failingEnvelopeSerializationThrows() throws {
        let sut = getSut()
        
        let envelopeWithInvalidData = givenEnvelopeWithInvalidData()
        let dsn = try givenDsn()
        
        XCTAssertThrowsError(try sut.createEnvelopeRequest(envelopeWithInvalidData, dsn: dsn))
    }
    
    func testCreateEnvelopeRequestWithUrl_failingEnvelopeSerializationThrows() throws {
        let sut = getSut()
        
        let envelopeWithInvalidData = givenEnvelopeWithInvalidData()
        let url = try givenUrl()
        
        XCTAssertThrowsError(try sut.createEnvelopeRequest(envelopeWithInvalidData, url: url))
    }
    
    func testCreateEnvelopeRequestWithDsn_shouldCompressBodyWithBrotli() throws {
        // -- Arrange --
        let sut = getSut()
        let envelope = givenEnvelope(itemType: SentryEnvelopeItemTypes.event)

        // -- Act --
        let request = try sut.createEnvelopeRequest(envelope, dsn: givenDsn())

        // -- Assert --
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Encoding"), "br")
        let body = try XCTUnwrap(request.httpBody)
        XCTAssertEqual(sentry_brotliDecompressedData(body), SentrySerializationSwift.data(with: envelope))
    }

    func testCreateEnvelopeRequestWithDsn_whenEnvelopeHasReplayVideo_shouldNotCompressBody() throws {
        // -- Arrange --
        let sut = getSut()
        let envelope = givenEnvelope(itemType: SentryEnvelopeItemTypes.replayVideo)

        // -- Act --
        let request = try sut.createEnvelopeRequest(envelope, dsn: givenDsn())

        // -- Assert --
        XCTAssertNil(request.value(forHTTPHeaderField: "Content-Encoding"))
        XCTAssertEqual(request.httpBody, SentrySerializationSwift.data(with: envelope))
    }

    func testCreateEnvelopeRequestWithUrl_whenEnvelopeHasReplayVideo_shouldNotCompressBody() throws {
        // -- Arrange --
        let sut = getSut()
        let envelope = givenEnvelope(itemType: SentryEnvelopeItemTypes.replayVideo)

        // -- Act --
        let request = try sut.createEnvelopeRequest(envelope, url: givenUrl())

        // -- Assert --
        XCTAssertNil(request.value(forHTTPHeaderField: "Content-Encoding"))
        XCTAssertEqual(request.httpBody, SentrySerializationSwift.data(with: envelope))
    }

    // Helper
    
    private func getSut() -> SentryNSURLRequestBuilder {
        return SentryNSURLRequestBuilder()
    }
    
    private func givenDsn() throws -> SentryDsn {
        return try TestConstants.dsn(username: "SentryDataCategoryMapperTests")
    }
                                                    
    private func givenUrl() throws -> URL {
        return try XCTUnwrap(URL(string: "sentry.io/test"))
    }
    
    private func givenEnvelope() -> SentryEnvelope {
        return SentryEnvelope(
            id: SentryId(),
            items: []
        )
    }
    
    private func givenEnvelope(itemType: String) -> SentryEnvelope {
        let data = Data(String(repeating: "payload", count: 100).utf8)
        let header = SentryEnvelopeItemHeader(type: itemType, length: UInt(data.count))
        return SentryEnvelope(id: SentryId(), singleItem: SentryEnvelopeItem(header: header, data: data))
    }

    private func givenEnvelopeWithInvalidData() -> SentryEnvelope {
        let sdkInfoWithInvalidJSON = SentrySdkInfo(
            name: SentryInvalidJSONString() as String,
            version: "8.0.0",
            integrations: [],
            features: [],
            packages: [],
            settings: SentrySDKSettings(dict: [:])
        )
        let headerWithInvalidJSON = SentryEnvelopeHeader(
            id: nil,
            sdkInfo: sdkInfoWithInvalidJSON,
            traceContext: nil
        )
        
        return SentryEnvelope(header: headerWithInvalidJSON, items: [])
    }
}
