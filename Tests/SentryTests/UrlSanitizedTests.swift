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

}
