@_spi(Private) @testable import Sentry
import XCTest

final class SentryErrorEventBuilderTests: XCTestCase {

    func testBuildExceptionEvent_whenExceptionHasUserInfo_shouldSetExceptionAndUserInfoContext() throws {
        // -- Arrange --
        let exception = NSException(name: NSExceptionName("My Custom exception"), reason: "User wants to crash", userInfo: ["key": "value"])

        // -- Act --
        let event = SentryErrorEventBuilder.buildExceptionEvent(exception)

        // -- Assert --
        XCTAssertEqual(event.level, .error)
        let sentryException = try XCTUnwrap(event.exceptions?.first)
        XCTAssertEqual(event.exceptions?.count, 1)
        XCTAssertEqual(sentryException.type, "My Custom exception")
        XCTAssertEqual(sentryException.value, "User wants to crash")
        let userInfo = try XCTUnwrap(event.context?["user info"] as? [String: Any])
        XCTAssertEqual(userInfo["key"] as? String, "value")
    }

    func testBuildExceptionEvent_whenExceptionHasNoUserInfo_shouldNotSetContext() {
        // -- Arrange --
        let exception = NSException(name: NSExceptionName("name"), reason: "reason", userInfo: nil)

        // -- Act --
        let event = SentryErrorEventBuilder.buildExceptionEvent(exception)

        // -- Assert --
        XCTAssertNil(event.context)
    }

    func testBuildErrorEvent_whenErrorHasUnderlyingErrors_shouldOrderExceptionsOldestFirst() throws {
        // -- Arrange --
        let leaf = NSError(domain: "leaf", code: 1)
        let middle = NSError(domain: "middle", code: 2, userInfo: [NSUnderlyingErrorKey: leaf])
        let root = NSError(domain: "root", code: 3, userInfo: [NSUnderlyingErrorKey: middle])

        // -- Act --
        let event = SentryErrorEventBuilder.buildErrorEvent(root)

        // -- Assert --
        XCTAssertEqual(event.level, .error)
        XCTAssertEqual(event.exceptions?.map { $0.type }, ["leaf", "middle", "root"])
        XCTAssertEqual(event.exceptions?.map { $0.value }, ["Code: 1", "Code: 2", "Code: 3"])
        let mechanism = try XCTUnwrap(event.exceptions?.last?.mechanism)
        XCTAssertEqual(mechanism.type, "NSError")
        XCTAssertEqual(mechanism.meta?.error?.domain, "root")
        XCTAssertEqual(mechanism.meta?.error?.code, 3)
    }

    func testBuildErrorEvent_whenUnderlyingErrorIsNotAnError_shouldOnlyReportRootError() {
        // -- Arrange --
        let error = NSError(domain: "root", code: 3, userInfo: [NSUnderlyingErrorKey: "not an error"])

        // -- Act --
        let event = SentryErrorEventBuilder.buildErrorEvent(error)

        // -- Assert --
        XCTAssertEqual(event.exceptions?.map { $0.type }, ["root"])
    }

    func testBuildErrorEvent_whenErrorHasDebugDescription_shouldUseItAsExceptionValue() {
        // -- Arrange --
        let error = NSError(domain: "domain", code: 7, userInfo: [NSDebugDescriptionErrorKey: "Custom description"])

        // -- Act --
        let event = SentryErrorEventBuilder.buildErrorEvent(error)

        // -- Assert --
        XCTAssertEqual(event.exceptions?.first?.value, "Custom description (Code: 7)")
    }

    func testBuildErrorEvent_whenErrorIsSwiftError_shouldUseSwiftDescriptionAsExceptionValue() {
        // -- Arrange --
        let error = TestSwiftError.somethingFailed as NSError

        // -- Act --
        let event = SentryErrorEventBuilder.buildErrorEvent(error)

        // -- Assert --
        XCTAssertEqual(event.exceptions?.first?.value, "somethingFailed (Code: 0)")
    }

    private enum TestSwiftError: Error {
        case somethingFailed
    }
}
