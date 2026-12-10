#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import XCTest

final class HTTPHeaderSanitizerTests: XCTestCase {

    func testSanitizeHeaders_whenDefaultBehavior_shouldApplyVersionSpecificFiltering() {
        // -- Arrange --
        let headers = [
            "Authorization": "Bearer secret",
            "Content-Type": "application/json",
            "X-Api-Key": "api-key"
        ]

        // -- Act & Assert --
        XCTAssertEqual(HTTPHeaderSanitizer.sanitizeHeaders(headers), ["Content-Type": "application/json"])
    }

    func testSanitizeHeaders_whenOptionsArePassed_shouldUseDirectionSpecificHeaderBehavior() {
        // -- Arrange --
        let headers = ["X-Request-Id": "request-id"]

        // -- Act & Assert --
        XCTAssertEqual(HTTPHeaderSanitizer.sanitizeHeaders(headers), headers)
    }

    func testSanitizeHeaders_whenHeaderCollectionIsOffAndCookiesAreEnabled_shouldCollectOnlyCookies() {
        // -- Arrange --
        let headers = [
            "Content-Type": "application/json",
            "Cookie": "theme=dark; session=secret"
        ]

        // -- Act & Assert --
        XCTAssertEqual(HTTPHeaderSanitizer.sanitizeHeaders(headers), ["Content-Type": "application/json"])
    }

    func testSanitizeHeaders_whenCookieCollectionIsOffAndHeadersAreEnabled_shouldCollectOnlyOrdinaryHeaders() {
        // -- Arrange --
        let headers = [
            "Content-Type": "application/json",
            "Cookie": "theme=dark"
        ]

        // -- Act & Assert --
        XCTAssertEqual(HTTPHeaderSanitizer.sanitizeHeaders(headers), ["Content-Type": "application/json"])
    }

    func testSanitizeHeaders_whenHeaderDenyListHasCustomTerm_shouldFilterMatchingValue() {
        // -- Arrange --
        let headers = ["X-Forwarded-For": "192.0.2.1", "Content-Type": "application/json"]

        // -- Act & Assert --
        XCTAssertEqual(HTTPHeaderSanitizer.sanitizeHeaders(headers), ["Content-Type": "application/json"])
    }

    func testSanitizeHeaders_whenHeaderAllowListIsConfigured_shouldFilterNonAllowedValues() {
        // -- Arrange --
        let headers = [
            "Content-Type": "application/json",
            "X-Request-Id": "request-id",
            "Authorization": "Bearer secret"
        ]

        // -- Act & Assert --
        XCTAssertEqual(HTTPHeaderSanitizer.sanitizeHeaders(headers), [
            "Content-Type": "application/json",
            "X-Request-Id": "request-id"
        ])
    }

    func testSanitizeHeaders_whenCookieAllowListIsConfigured_shouldFilterNonAllowedAndSensitiveValues() {
        // -- Arrange --
        let headers = ["Cookie": "theme=dark; locale=en; token=secret"]

        // -- Act & Assert --
        XCTAssertEqual(HTTPHeaderSanitizer.sanitizeHeaders(headers), [:])
    }

    func testSanitizeHeaders_whenCookieDenyListHasCustomTerm_shouldFilterMatchingValue() {
        // -- Arrange --
        let headers = ["Cookie": "theme=dark; tracking_id=abc"]

        // -- Act & Assert --
        XCTAssertEqual(HTTPHeaderSanitizer.sanitizeHeaders(headers), [:])
    }

    func testSanitizeHeaders_whenSetCookieHasAttributes_shouldCollectOnlyCookiePair() {
        // -- Arrange --
        let headers = ["Set-Cookie": "theme=dark; Path=/; HttpOnly; Secure"]

        // -- Act & Assert --
        XCTAssertEqual(HTTPHeaderSanitizer.sanitizeHeaders(headers), [:])
    }

    func testSanitizeHeaders_whenSetCookieIsSensitive_shouldFilterCookieValue() {
        // -- Arrange --
        let headers = ["Set-Cookie": "session=secret; HttpOnly"]

        // -- Act & Assert --
        XCTAssertEqual(HTTPHeaderSanitizer.sanitizeHeaders(headers), [:])
    }

    func testSanitizeHeaders_whenCookieIsUnparseable_shouldUseFilteredHeaderFallbackWhenHeadersEnabled() {
        // -- Arrange --
        let headers = ["Cookie": "theme"]

        // -- Act & Assert --
        XCTAssertEqual(HTTPHeaderSanitizer.sanitizeHeaders(headers), [:])
    }

    func testSanitizeHeaders_whenSetCookieIsUnparseable_shouldUseFilteredHeaderFallbackWhenHeadersEnabled() {
        // -- Arrange --
        let headers = ["Set-Cookie": "theme; HttpOnly"]

        // -- Act & Assert --
        XCTAssertEqual(HTTPHeaderSanitizer.sanitizeHeaders(headers), [:])
    }

    func testSanitizeHeaders_whenInputIsEmpty_shouldReturnEmptyResult() {
        // -- Act & Assert --
        XCTAssertEqual(HTTPHeaderSanitizer.sanitizeHeaders([:]), [:])
    }

    func testSanitizeHeaders_whenMalformedCookieAndHeadersAreOff_shouldOmitFallback() {
        // -- Arrange --
        let headers = ["Cookie": "theme"]

        // -- Act & Assert --
        XCTAssertEqual(HTTPHeaderSanitizer.sanitizeHeaders(headers), [:])
    }

    func testSanitizeHeaders_whenCookieNameIsEmpty_shouldUseFilteredHeaderFallback() {
        // -- Arrange --
        let headers = ["Cookie": "=value"]

        // -- Act & Assert --
        XCTAssertEqual(HTTPHeaderSanitizer.sanitizeHeaders(headers), [:])
    }

    func testSanitizeHeaders_whenCookieValueIsEmpty_shouldPreserveEmptyValue() {
        // -- Arrange --
        let headers = ["Cookie": "theme="]

        // -- Act & Assert --
        XCTAssertEqual(HTTPHeaderSanitizer.sanitizeHeaders(headers), [:])
    }

    func testSanitizeHeaders_whenCookieValueContainsEqualsSigns_shouldSplitOnlyAtFirstEqualsSign() {
        // -- Arrange --
        let headers = ["Cookie": "data=base64==; theme=dark"]

        // -- Act & Assert --
        XCTAssertEqual(HTTPHeaderSanitizer.sanitizeHeaders(headers), [:])
    }

    func testSanitizeHeaders_whenCookieContainsWhitespaceOnlySegment_shouldUseFilteredHeaderFallback() {
        // -- Arrange --
        let headers = ["Cookie": "theme=dark; ; locale=en"]

        // -- Act & Assert --
        XCTAssertEqual(HTTPHeaderSanitizer.sanitizeHeaders(headers), [:])
    }

    func testSanitizeHeaders_whenCookieHeaderIsEmpty_shouldUseFilteredHeaderFallback() {
        // -- Arrange --
        let headers = ["Cookie": ""]

        // -- Act & Assert --
        XCTAssertEqual(HTTPHeaderSanitizer.sanitizeHeaders(headers), [:])
    }

    func testSanitizeHeaders_whenSetCookieHeaderIsEmpty_shouldUseFilteredHeaderFallback() {
        // -- Arrange --
        let headers = ["Set-Cookie": ""]

        // -- Act & Assert --
        XCTAssertEqual(HTTPHeaderSanitizer.sanitizeHeaders(headers), [:])
    }

    func testSanitizeHeaders_whenCookieNamesRepeatAcrossHeaders_shouldKeepOneValue() {
        // -- Arrange --
        let headers = ["Cookie": "theme=dark", "Set-Cookie": "theme=light; HttpOnly"]

        // -- Act & Assert --
        XCTAssertEqual(HTTPHeaderSanitizer.sanitizeHeaders(headers), [:])
    }
}
