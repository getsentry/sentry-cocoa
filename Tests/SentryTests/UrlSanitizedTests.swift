@_spi(Private) @testable import Sentry
import Foundation
import XCTest

final class UrlSanitizedTests: XCTestCase {

    private func createSUT(url: URL) -> UrlSanitized {
        UrlSanitized(URL: url, options: SentryDataCollection.Options())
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
        XCTAssertEqual(sut.sanitizedUrl, "http://sentry.io?query=value&query2=value2")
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
        XCTAssertEqual(sanitizedUrl, "http://sentry.io?query=value")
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
        XCTAssertEqual(sut.sanitizedUrl, "http://[Filtered]:[Filtered]@sentry.io?query=value")
        XCTAssertEqual(sut.query, "query=value")
    }

    func testInit_whenQueryUsesDefaultDenyList_shouldFilterSensitiveValues() throws {
        // -- Arrange --
        let url = URL(string: "http://sentry.io?token=abc&page=2")!
        let options = SentryDataCollection.Options()

        // -- Act --
        let sut = UrlSanitized(URL: url, options: options)

        // -- Assert --
        XCTAssertEqual(sut.query, "token=[Filtered]&page=2")
    }

    func testInit_whenQueryUsesCustomDenyList_shouldFilterMatchingValues() throws {
        // -- Arrange --
        let url = URL(string: "http://sentry.io?email=user@example.com&page=2")!
        let options = SentryDataCollection.Options(urlQueryParams: .denyList(terms: ["email"]))

        // -- Act --
        let sut = UrlSanitized(URL: url, options: options)

        // -- Assert --
        XCTAssertEqual(sut.query, "email=[Filtered]&page=2")
    }

    func testInit_whenQueryCollectionIsOff_shouldRemoveQuery() throws {
        // -- Arrange --
        let url = URL(string: "http://sentry.io?query=value")!
        let options = SentryDataCollection.Options(urlQueryParams: .off)

        // -- Act --
        let sut = UrlSanitized(URL: url, options: options)

        // -- Assert --
        XCTAssertNil(sut.query)
        XCTAssertNil(sut.queryItems)
        XCTAssertEqual(sut.sanitizedUrl, "http://sentry.io")
    }

    func testInit_whenQueryUsesAllowList_shouldOnlyKeepAllowedValues() throws {
        // -- Arrange --
        let url = URL(string: "http://sentry.io?page=2&sort=asc&token=abc")!
        let options = SentryDataCollection.Options(
            urlQueryParams: .allowList(terms: ["page", "token"])
        )

        // -- Act --
        let sut = UrlSanitized(URL: url, options: options)

        // -- Assert --
        XCTAssertEqual(sut.query, "page=2&sort=[Filtered]&token=[Filtered]")
    }

    func testInit_whenQueryContainsRepeatedKeys_shouldPreserveEveryItem() throws {
        // -- Arrange --
        let url = URL(string: "http://sentry.io?token=abc&token=def&page=2")!
        let options = SentryDataCollection.Options()

        // -- Act --
        let sut = UrlSanitized(URL: url, options: options)

        // -- Assert --
        XCTAssertEqual(sut.query, "token=[Filtered]&token=[Filtered]&page=2")
        XCTAssertEqual(sut.queryItems?.count, 3)
    }

    func testInit_whenQueryContainsValuelessItem_shouldPreserveIt() throws {
        // -- Arrange --
        let url = URL(string: "http://sentry.io?debug&other")!
        let options = SentryDataCollection.Options(urlQueryParams: .allowList(terms: ["debug"]))

        // -- Act --
        let sut = UrlSanitized(URL: url, options: options)

        // -- Assert --
        XCTAssertEqual(sut.query, "debug&other=[Filtered]")
    }

    func testInit_whenQueryContainsPercentEncodedValues_shouldReconstructQuery() throws {
        // -- Arrange --
        let url = URL(string: "http://sentry.io?search=hello%20world&redirect=a%26b")!
        let options = SentryDataCollection.Options()

        // -- Act --
        let sut = UrlSanitized(URL: url, options: options)

        // -- Assert --
        XCTAssertEqual(sut.query, "search=hello world&redirect=a&b")
    }

    func testInit_whenQueryIsUnparseable_shouldFilterEntireQuery() throws {
        // -- Arrange --
        let url = URL(string: "http://sentry.io?query=%FF")!
        let options = SentryDataCollection.Options()

        // -- Act --
        let sut = UrlSanitized(URL: url, options: options)

        // -- Assert --
        XCTAssertEqual(sut.query, "[Filtered]")
    }

    func testFragment_whenPairHasSensitiveKey_shouldFilterValue() {
        // -- Arrange --
        let url = URL(string: "http://sentry.io#access_token=abc123&state=xyz")!
        let options = SentryDataCollection.Options()

        // -- Act --
        let sut = UrlSanitized(URL: url, options: options)

        // -- Assert --
        XCTAssertEqual(sut.fragment, "access_token=[Filtered]&state=xyz")
    }

    func testFragment_whenHashRouteHasQuery_shouldFilterOnlyQueryValues() {
        // -- Arrange --
        let url = URL(string: "http://sentry.io#/callback?token=abc&page=2")!
        let options = SentryDataCollection.Options()

        // -- Act --
        let sut = UrlSanitized(URL: url, options: options)

        // -- Assert --
        XCTAssertEqual(sut.fragment, "/callback?token=[Filtered]&page=2")
    }

    func testFragment_whenNotKeyValuePair_shouldKeepFragment() {
        // -- Arrange --
        let url = URL(string: "http://sentry.io#/settings/token")!
        let options = SentryDataCollection.Options()

        // -- Act --
        let sut = UrlSanitized(URL: url, options: options)

        // -- Assert --
        XCTAssertEqual(sut.fragment, "/settings/token")
    }

    func testFragment_whenSensitiveKeyIsPercentEncoded_shouldFilterValue() {
        // -- Arrange --
        let url = URL(string: "http://sentry.io#access%5Ftoken=abc")!
        let options = SentryDataCollection.Options()

        // -- Act --
        let sut = UrlSanitized(URL: url, options: options)

        // -- Assert --
        XCTAssertEqual(sut.fragment, "access_token=[Filtered]")
    }

    func testFragment_whenSensitiveValueContainsEncodedSeparators_shouldFilterWholeValue() {
        // -- Arrange --
        let url = URL(string: "http://sentry.io#token=abc%26def%3Dghi&page=2")!
        let options = SentryDataCollection.Options()

        // -- Act --
        let sut = UrlSanitized(URL: url, options: options)

        // -- Assert --
        XCTAssertEqual(sut.fragment, "token=[Filtered]&page=2")
    }

    func testFragment_whenCollectionIsOff_shouldRemoveFragment() {
        // -- Arrange --
        let url = URL(string: "http://sentry.io#details")!
        let options = SentryDataCollection.Options(urlQueryParams: .off)

        // -- Act --
        let sut = UrlSanitized(URL: url, options: options)

        // -- Assert --
        XCTAssertNil(sut.fragment)
    }

    func testFragment_whenUsingCustomDenyList_shouldFilterMatchingValues() {
        // -- Arrange --
        let url = URL(string: "http://sentry.io#email=user@example.com&page=2")!
        let options = SentryDataCollection.Options(urlQueryParams: .denyList(terms: ["email"]))

        // -- Act --
        let sut = UrlSanitized(URL: url, options: options)

        // -- Assert --
        XCTAssertEqual(sut.fragment, "email=[Filtered]&page=2")
    }

    func testFragment_whenUsingAllowList_shouldOnlyKeepAllowedValues() {
        // -- Arrange --
        let url = URL(string: "http://sentry.io#details&page=2&sort=asc&token=abc")!
        let options = SentryDataCollection.Options(urlQueryParams: .allowList(terms: ["page", "token"]))

        // -- Act --
        let sut = UrlSanitized(URL: url, options: options)

        // -- Assert --
        XCTAssertEqual(sut.fragment, "details&page=2&sort=[Filtered]&token=[Filtered]")
    }
}
