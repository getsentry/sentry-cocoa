@_spi(Private) @testable import Sentry
import SentryTestUtils
import XCTest

class SentryNSURLRequestTests: XCTestCase {
    
    private static let dsnAsString = TestConstants.dsnAsString(username: "SentryNSURLRequestTests")
    private static func dsn() throws -> SentryDsn {
        try TestConstants.dsn(username: "SentryNSURLRequestTests")
    }
    
    func testRequestWithEnvelopeEndpoint() throws {
        let request = try SentryURLRequestFactory.envelopeRequest(with: SentryNSURLRequestTests.dsn(), data: Data())
        let string = try XCTUnwrap(request.url?.absoluteString as? NSString)
        XCTAssertTrue(string.hasSuffix("/envelope/"))
    }
    
    func testRequestWithEnvelopeEndpoint_hasUserAgentWithSdkNameAndVersion() throws {
        let request = try XCTUnwrap(SentryURLRequestFactory.envelopeRequest(with: SentryNSURLRequestTests.dsn(), data: Data()))
        XCTAssertEqual(request.allHTTPHeaderFields?["User-Agent"], "\(SentryMeta.sdkName)/\(SentryMeta.versionString)")
    }

    func testEnvelopeRequest_shouldCompressBodyWithBrotli() throws {
        // -- Arrange --
        let data = Data(String(repeating: #"{"type":"event"}\#n"#, count: 100).utf8)

        // -- Act --
        let request = try SentryURLRequestFactory.envelopeRequest(with: SentryNSURLRequestTests.dsn(), data: data)

        // -- Assert --
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Encoding"), "br")
        let body = try XCTUnwrap(request.httpBody)
        XCTAssertLessThan(body.count, data.count)
        XCTAssertEqual(sentry_brotliDecompressedData(body), data)
    }

    func testEnvelopeRequest_whenCompressBodyIsFalse_shouldSendBodyAsIsWithoutContentEncoding() throws {
        // -- Arrange --
        let data = Data(String(repeating: #"{"type":"event"}\#n"#, count: 100).utf8)

        // -- Act --
        let request = try SentryURLRequestFactory.envelopeRequest(with: SentryNSURLRequestTests.dsn(), data: data, compressBody: false)

        // -- Assert --
        XCTAssertNil(request.value(forHTTPHeaderField: "Content-Encoding"))
        XCTAssertEqual(request.httpBody, data)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/x-sentry-envelope")
    }
}
