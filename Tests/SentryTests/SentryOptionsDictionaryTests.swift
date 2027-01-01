#if SWIFT_PACKAGE
@_spi(Private) @testable import Sentry
#else
@_spi(Private) import Sentry
#endif
import XCTest

final class SentryOptionsDictionaryTests: XCTestCase {
    func testInitWithDictionary_whenSpotlightEnabledAndDsnNotProvided_shouldInitializeWithoutDsn() throws {
        // -- Arrange --
        let dictionaries: [[String: Any]] = [
            ["enableSpotlight": true],
            ["enableSpotlight": true, "dsn": ""],
            ["enableSpotlight": true, "dsn": " \n"],
            ["enableSpotlight": true, "dsn": NSNull()]
        ]

        for dictionary in dictionaries {
            // -- Act --
            let options = try Options(dictionary: dictionary)

            // -- Assert --
            XCTAssertTrue(options.enableSpotlight, "\(dictionary)")
            XCTAssertNil(options.dsn, "\(dictionary)")
            XCTAssertNil(options.parsedDsn, "\(dictionary)")
        }
    }

    func testInitWithDictionary_whenSpotlightEnabledAndDsnInvalid_shouldThrow() {
        // -- Arrange --
        let invalidDsns: [Any] = ["https://sentry.io", true]

        for dsn in invalidDsns {
            // -- Act & Assert --
            XCTAssertThrowsError(try Options(dictionary: ["enableSpotlight": true, "dsn": dsn]), "\(dsn)")
        }
    }

    func testInitWithDictionary_whenSpotlightDisabledAndDsnNotProvided_shouldThrow() {
        XCTAssertThrowsError(try Options(dictionary: ["enableSpotlight": false]))
        XCTAssertThrowsError(try Options(dictionary: ["enableSpotlight": false, "dsn": ""]))
    }

    func testInitWithDictionary_whenUserPersistenceConfigured_shouldUseBooleanValue() throws {
        // -- Arrange --
        let base: [String: Any] = ["dsn": "https://username:password@sentry.io/1"]

        // -- Act --
        let defaults = try Options(dictionary: base)
        let enabled = try Options(dictionary: base.merging(["enableScopePersistence": true]) { _, value in value })
        let disabled = try Options(dictionary: base.merging(["enableScopePersistence": false]) { _, value in value })

        // -- Assert --
        XCTAssertTrue(defaults.enableScopePersistence)
        XCTAssertTrue(enabled.enableScopePersistence)
        XCTAssertFalse(disabled.enableScopePersistence)
    }

    func testInitWithDictionary_whenAttachAllThreadsConfigured_shouldUseBooleanValue() throws {
        // -- Arrange --
        let base: [String: Any] = ["dsn": "https://username:password@sentry.io/1"]

        // -- Act --
        let defaults = try Options(dictionary: base)
        let enabled = try Options(dictionary: base.merging(["attachAllThreads": true]) { _, value in value })
        let disabled = try Options(dictionary: base.merging(["attachAllThreads": false]) { _, value in value })

        // -- Assert --
        XCTAssertFalse(defaults.attachAllThreads)
        XCTAssertTrue(enabled.attachAllThreads)
        XCTAssertFalse(disabled.attachAllThreads)
    }

    func testInitWithDictionary_whenDataSwizzlingConfigured_shouldUseBooleanValue() throws {
        // -- Arrange --
        let base: [String: Any] = ["dsn": "https://username:password@sentry.io/1"]

        // -- Act --
        let defaults = try Options(dictionary: base)
        let enabled = try Options(dictionary: base.merging(["enableDataSwizzling": true]) { _, value in value })
        let disabled = try Options(dictionary: base.merging(["enableDataSwizzling": false]) { _, value in value })

        // -- Assert --
        XCTAssertTrue(defaults.enableDataSwizzling)
        XCTAssertTrue(enabled.enableDataSwizzling)
        XCTAssertFalse(disabled.enableDataSwizzling)
    }

    func testInitWithDictionary_whenAttachAllThreadsIsBridgedValue_shouldApplyValueOrKeepDefault() throws {
        // -- Arrange --
        let cases: [(value: Any, expected: Bool)] = [
            (NSNumber(value: 1), true),
            (NSNumber(value: 0), false),
            ("true", true),
            ("false", false),
            (NSNull(), false)
        ]

        for testCase in cases {
            // -- Act --
            let options = try Options(dictionary: [
                "dsn": "https://username:password@sentry.io/1",
                "attachAllThreads": testCase.value
            ])

            // -- Assert --
            XCTAssertEqual(options.attachAllThreads, testCase.expected, "Value: \(testCase.value)")
        }
    }

    func testInitWithDictionary_whenDataSwizzlingIsBridgedValue_shouldApplyValueOrKeepDefault() throws {
        // -- Arrange --
        let cases: [(value: Any, expected: Bool)] = [
            (NSNumber(value: 1), true),
            (NSNumber(value: 0), false),
            ("true", true),
            ("false", false),
            (NSNull(), true)
        ]

        for testCase in cases {
            // -- Act --
            let options = try Options(dictionary: [
                "dsn": "https://username:password@sentry.io/1",
                "enableDataSwizzling": testCase.value
            ])

            // -- Assert --
            XCTAssertEqual(options.enableDataSwizzling, testCase.expected, "Value: \(testCase.value)")
        }
    }

    func testInitWithDictionary_whenValidValues_shouldPopulateOptions() throws {
        // -- Arrange --
        let dictionary: [String: Any] = [
            "dsn": "https://username:password@sentry.io/1",
            "debug": true,
            "environment": "staging",
            "release": "1.2.3",
            "sampleRate": 0.25,
            "enableMemoryIntrospection": true
        ]

        // -- Act --
        let options = try Options(dictionary: dictionary)

        // -- Assert --
        XCTAssertEqual(options.dsn, "https://username:password@sentry.io/1")
        XCTAssertNotNil(options.parsedDsn)
        XCTAssertTrue(options.debug)
        XCTAssertEqual(options.environment, "staging")
        XCTAssertEqual(options.releaseName, "1.2.3")
        XCTAssertEqual(options.sampleRate?.doubleValue, 0.25)
        XCTAssertTrue(options.enableMemoryIntrospection)
    }

    func testInitWithDictionary_whenBeforeSendTransactionIsBlock_shouldSetCallback() throws {
        // -- Arrange --
        let callback: @convention(block) (Transaction, Hint) -> Transaction? = { transaction, _ in transaction }

        // -- Act --
        let options = try Options(dictionary: [
            "dsn": "https://username:password@sentry.io/1",
            "beforeSendTransaction": callback
        ])

        // -- Assert --
        XCTAssertNotNil(options.beforeSendTransaction)
    }

#if canImport(WebKit) && (os(iOS) || os(macOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
    func testInitWithDictionary_whenWebViewTracingHasAllowedHosts_shouldSetOption() throws {
        // -- Act --
        let options = try Options(dictionary: [
            "dsn": "https://username:password@sentry.io/1",
            "webViewTracing": ["allowedHosts": ["example.com", 42, "app.example.com"]]
        ])

        // -- Assert --
        XCTAssertEqual(options.webViewTracing?.allowedHosts, ["example.com", "app.example.com"])
    }

    func testInitWithDictionary_whenWebViewTracingNotSet_shouldBeNil() throws {
        // -- Act --
        let options = try Options(dictionary: ["dsn": "https://username:password@sentry.io/1"])

        // -- Assert --
        XCTAssertNil(options.webViewTracing)
    }

    func testInitWithDictionary_whenWebViewTracingIsMalformed_shouldBeNil() throws {
        // -- Act --
        let dsn = "https://username:password@sentry.io/1"
        let notADictionary = try Options(dictionary: ["dsn": dsn, "webViewTracing": ["example.com"]])
        let missingHosts = try Options(dictionary: ["dsn": dsn, "webViewTracing": ["hosts": ["example.com"]]])

        // -- Assert --
        XCTAssertNil(notADictionary.webViewTracing)
        XCTAssertNil(missingHosts.webViewTracing)
    }
#endif

    func testInitWithDictionary_whenMemoryIntrospectionNotSet_shouldDefaultToFalse() throws {
        // -- Arrange --
        let dictionary: [String: Any] = [
            "dsn": "https://username:password@sentry.io/1"
        ]

        // -- Act --
        let options = try Options(dictionary: dictionary)

        // -- Assert --
        XCTAssertFalse(options.enableMemoryIntrospection)
    }

    func testInitWithDictionary_whenFailedRequestStatusCodesIsPresent_shouldSetRanges() throws {
        // -- Arrange --
        let dictionary: [String: Any] = [
            "dsn": "https://username:password@sentry.io/1",
            "failedRequestStatusCodes": [HttpStatusCodeRange(min: 400, max: 599)]
        ]

        // -- Act --
        let options = try Options(dictionary: dictionary)

        // -- Assert --
        XCTAssertEqual(options.failedRequestStatusCodes.count, 1)
        let range = try XCTUnwrap(options.failedRequestStatusCodes.first)
        XCTAssertEqual(range.min, 400)
        XCTAssertEqual(range.max, 599)
    }

    func testInitWithDictionary_whenFailedRequestStatusCodesIsNull_shouldUseDefault() throws {
        // -- Arrange --
        let dictionary: [String: Any] = [
            "dsn": "https://username:password@sentry.io/1",
            "failedRequestStatusCodes": NSNull()
        ]

        // -- Act --
        let options = try Options(dictionary: dictionary)

        // -- Assert --
        XCTAssertEqual(options.failedRequestStatusCodes.count, 1)
        let range = try XCTUnwrap(options.failedRequestStatusCodes.first)
        XCTAssertEqual(range.min, 500)
        XCTAssertEqual(range.max, 599)
    }
}
