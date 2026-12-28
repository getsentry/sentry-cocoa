#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import Foundation
import XCTest

final class UrlSanitizedTests: XCTestCase {

    private func createSUT(url: URL) -> UrlSanitized {
        UrlSanitized(URL: url)
    }

    func testInit_whenURLHasNoQueryOrFragment_shouldReturnSanitizedURL() {
        // -- Arrange --
        let url = URL(string: "http://sentry.io")!

        // -- Act --
        let sut = createSUT(url: url)

        // -- Assert --
        XCTAssertEqual(sut.sanitizedUrl, "http://sentry.io")
    }

    func testInit_whenURLHasQueryAndFragment_shouldSeparateComponents() {
        // -- Arrange --
        let url = URL(string: "http://sentry.io?query=value&query2=value2#fragment")!

        // -- Act --
        let sut = createSUT(url: url)

        // -- Assert --
        XCTAssertEqual(sut.sanitizedUrl, "http://sentry.io")
        XCTAssertEqual(sut.sanitizedBaseUrl, "http://sentry.io")
        XCTAssertEqual(sut.query, "query=value&query2=value2")
        XCTAssertEqual(sut.fragment, "fragment")
    }

    func testSanitizedUrl_whenRemovingComponents_shouldNotModifyStoredComponents() {
        // -- Arrange --
        let url = URL(string: "http://sentry.io?query=value#fragment")!
        let sut = createSUT(url: url)

        // -- Act --
        let sanitizedUrl = sut.sanitizedUrl

        // -- Assert --
        XCTAssertEqual(sanitizedUrl, "http://sentry.io")
        XCTAssertEqual(sut.query, "query=value")
        XCTAssertEqual(sut.fragment, "fragment")
    }

    func testSanitizedBaseUrl_whenURLHasNoQueryOrFragment_shouldReturnFullURL() {
        // -- Arrange --
        let url = URL(string: "http://sentry.io")!

        // -- Act --
        let sut = createSUT(url: url)

        // -- Assert --
        XCTAssertEqual(sut.sanitizedBaseUrl, "http://sentry.io")
    }

    func testSanitizedBaseUrl_whenURLHasQuery_shouldRemoveQuery() {
        // -- Arrange --
        let url = URL(string: "http://sentry.io?query=value")!

        // -- Act --
        let sut = createSUT(url: url)

        // -- Assert --
        XCTAssertEqual(sut.sanitizedBaseUrl, "http://sentry.io")
    }

    func testSanitizedBaseUrl_whenURLHasFragment_shouldRemoveFragment() {
        // -- Arrange --
        let url = URL(string: "http://sentry.io#fragment")!

        // -- Act --
        let sut = createSUT(url: url)

        // -- Assert --
        XCTAssertEqual(sut.sanitizedBaseUrl, "http://sentry.io")
    }

    func testSanitizedBaseUrl_whenURLHasQueryAndFragment_shouldRemoveBoth() {
        // -- Arrange --
        let url = URL(string: "http://sentry.io?query=value#fragment")!

        // -- Act --
        let sut = createSUT(url: url)

        // -- Assert --
        XCTAssertEqual(sut.sanitizedBaseUrl, "http://sentry.io")
    }

    func testSanitizedBaseUrl_whenFragmentContainsQuery_shouldRemoveFragment() {
        // -- Arrange --
        let url = URL(string: "http://sentry.io#/users?id=1")!

        // -- Act --
        let sut = createSUT(url: url)

        // -- Assert --
        XCTAssertEqual(sut.sanitizedBaseUrl, "http://sentry.io")
    }

    func testSanitizedUrl_whenPercentEncodingIsInvalid_shouldPreserveEncodedURL() {
        // -- Arrange --
        let url = URL(string: "http://sentry.io/%FF")!

        // -- Act --
        let sut = createSUT(url: url)

        // -- Assert --
        XCTAssertEqual(sut.sanitizedUrl, "http://sentry.io/%FF")
    }

    func testSanitizedBaseUrl_whenPercentEncodingIsInvalid_shouldPreserveEncodedURL() {
        // -- Arrange --
        let url = URL(string: "http://sentry.io/%FF")!

        // -- Act --
        let sut = createSUT(url: url)

        // -- Assert --
        XCTAssertEqual(sut.sanitizedBaseUrl, "http://sentry.io/%FF")
    }

    func testSanitizedBaseUrl_whenURLHasCredentials_shouldFilterCredentials() {
        // -- Arrange --
        let url = URL(string: "http://User:Password@sentry.io?query=value#fragment")!

        // -- Act --
        let sut = createSUT(url: url)

        // -- Assert --
        XCTAssertEqual(sut.sanitizedBaseUrl, "http://[Filtered]:[Filtered]@sentry.io")
    }

    func testInit_whenURLHasUserAndPassword_shouldFilterCredentials() {
        // -- Arrange --
        let url = URL(string: "http://User:Password@sentry.io")!

        // -- Act --
        let sut = createSUT(url: url)

        // -- Assert --
        XCTAssertEqual(sut.sanitizedUrl, "http://[Filtered]:[Filtered]@sentry.io")
    }

    func testInit_whenURLHasUserPasswordAndQuery_shouldFilterOnlyCredentialsInSanitizedURL() {
        // -- Arrange --
        let url = URL(string: "http://User:Password@sentry.io?query=value")!

        // -- Act --
        let sut = createSUT(url: url)

        // -- Assert --
        XCTAssertEqual(sut.sanitizedUrl, "http://[Filtered]:[Filtered]@sentry.io")
        XCTAssertEqual(sut.query, "query=value")
    }

    func testFragment_whenPairHasSensitiveKey_shouldFilterValue() {
        // -- Arrange --
        let url = URL(string: "http://sentry.io#access_token=abc123&state=xyz")!

        // -- Act --
        let sut = UrlSanitized(URL: url)

        // -- Assert --
        XCTAssertEqual(sut.fragment, "access_token=[Filtered]&state=xyz")
    }

    func testFragment_whenHashRouteHasQuery_shouldFilterOnlyQueryValues() {
        // -- Arrange --
        let url = URL(string: "http://sentry.io#/callback?token=abc&page=2")!

        // -- Act --
        let sut = UrlSanitized(URL: url)

        // -- Assert --
        XCTAssertEqual(sut.fragment, "/callback?token=[Filtered]&page=2")
    }

    func testFragment_whenNotKeyValuePair_shouldKeepFragment() {
        // -- Arrange --
        let url = URL(string: "http://sentry.io#/settings/token")!

        // -- Act --
        let sut = UrlSanitized(URL: url)

        // -- Assert --
        XCTAssertEqual(sut.fragment, "/settings/token")
    }

    func testFragment_whenSensitiveKeyIsPercentEncoded_shouldFilterValue() {
        // -- Arrange --
        let url = URL(string: "http://sentry.io#access%5Ftoken=abc")!

        // -- Act --
        let sut = UrlSanitized(URL: url)

        // -- Assert --
        XCTAssertEqual(sut.fragment, "access_token=[Filtered]")
    }

    func testFragment_whenSensitiveValueContainsEncodedSeparators_shouldFilterWholeValue() {
        // -- Arrange --
        let url = URL(string: "http://sentry.io#token=abc%26def%3Dghi&page=2")!

        // -- Act --
        let sut = UrlSanitized(URL: url)

        // -- Assert --
        XCTAssertEqual(sut.fragment, "token=[Filtered]&page=2")
    }

    func testQuery_whenPairHasSensitiveKey_shouldFilterValue() {
        // -- Arrange --
        let url = URL(string: "http://sentry.io?token=abc&page=2")!

        // -- Act --
        let sut = UrlSanitized(URL: url)

        // -- Assert --
        XCTAssertEqual(sut.query, "token=[Filtered]&page=2")
        XCTAssertEqual(sut.queryItems?.first?.value, "[Filtered]")
        XCTAssertEqual(sut.queryItems?.last?.value, "2")
    }

    func testQuery_whenKeyIsRepeated_shouldFilterEveryValue() {
        // -- Arrange --
        let url = URL(string: "http://sentry.io?Password=a&Password=b")!

        // -- Act --
        let sut = UrlSanitized(URL: url)

        // -- Assert --
        XCTAssertEqual(sut.query, "Password=[Filtered]&Password=[Filtered]")
    }

    func testQuery_whenNoSensitiveKeys_shouldKeepQuery() {
        // -- Arrange --
        let url = URL(string: "http://sentry.io?debug&search=hello%20world&redirect=a%26b")!

        // -- Act --
        let sut = UrlSanitized(URL: url)

        // -- Assert --
        XCTAssertEqual(sut.query, "debug&search=hello world&redirect=a&b")
    }
}
