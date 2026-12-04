#if SWIFT_PACKAGE && !SDK_V10
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import XCTest

final class SentryHangOptionsTests: XCTestCase {
    func testHangs_whenDefault_shouldUseIndependentTimingDefaults() {
        // -- Arrange --
        let options = Options()
        #if !SDK_V10
        options.appHangTimeoutInterval = 5
        #endif

        // -- Act --
        let hangs = options.experimental.hangs

        // -- Assert --
        #if !SDK_V10
        XCTAssertFalse(hangs.enableV3)
        #endif
        XCTAssertEqual(hangs.profilingThreshold.timeInterval, 0.25)
        XCTAssertEqual(hangs.profilingSampleInterval.timeInterval, 0.05)
        XCTAssertEqual(hangs.reportingThreshold.timeInterval, 1)
        XCTAssertEqual(hangs.profilingMaxDuration.timeInterval, 10)
        XCTAssertNil(hangs.beforeSendHang)
    }

    func testThresholds_whenNonPositive_shouldNormalizeToZero() {
        for value in [0.0, -0.001, -1.0] {
            // -- Arrange --
            let hangs = SentryHangOptions()

            // -- Act --
            hangs.profilingThreshold = .seconds(value)
            hangs.reportingThreshold = .seconds(value)

            // -- Assert --
            XCTAssertEqual(hangs.profilingThreshold, .seconds(0))
            XCTAssertEqual(hangs.reportingThreshold, .seconds(0))
        }
    }

    func testSampling_whenNonPositive_shouldRestoreDefaultsRatherThanPreviousValues() {
        for value in [0.0, -0.001, -1.0] {
            // -- Arrange --
            let hangs = SentryHangOptions()
            hangs.profilingSampleInterval = .milliseconds(25)
            hangs.profilingMaxDuration = .seconds(5)

            // -- Act --
            hangs.profilingSampleInterval = .seconds(value)
            hangs.profilingMaxDuration = .seconds(value)

            // -- Assert --
            XCTAssertEqual(hangs.profilingSampleInterval, .milliseconds(50))
            XCTAssertEqual(hangs.profilingMaxDuration, .seconds(10))
        }
    }

    func testTimings_whenOneAttosecond_shouldPreservePositivePrecision() {
        // -- Arrange --
        let hangs = SentryHangOptions()
        let duration = SentryDuration(secondsComponent: 0, attosecondsComponent: 1)

        // -- Act --
        hangs.profilingThreshold = duration
        hangs.profilingSampleInterval = duration
        hangs.reportingThreshold = duration
        hangs.profilingMaxDuration = duration

        // -- Assert --
        XCTAssertEqual(hangs.profilingThreshold, duration)
        XCTAssertEqual(hangs.profilingSampleInterval, duration)
        XCTAssertEqual(hangs.reportingThreshold, duration)
        XCTAssertEqual(hangs.profilingMaxDuration, duration)
    }

    func testInvalidTimings_whenRejected_shouldEmitWarnings() {
        // -- Arrange --
        let oldDebug = SentrySDKLog.isDebug
        let oldLevel = SentrySDKLog.diagnosticLevel
        let oldOutput = SentrySDKLog.getLogOutput()
        defer {
            SentrySDKLog._configure(oldDebug, diagnosticLevel: oldLevel)
            SentrySDKLog.setOutput(oldOutput)
        }
        let logOutput = TestLogOutput(logsToConsole: false, thread: Thread.current)
        SentrySDKLog.setLogOutput(logOutput)
        SentrySDKLog._configure(true, diagnosticLevel: .warning)
        let hangs = SentryHangOptions()

        // -- Act --
        hangs.profilingSampleInterval = .seconds(0)
        hangs.profilingMaxDuration = .seconds(-1)
        hangs.apply(optionsDictionary: ["hangs": ["reportingThreshold": Double.nan]])

        // -- Assert --
        XCTAssertTrue(logOutput.loggedMessages.contains { $0.contains("[warning]") && $0.contains("profilingSampleInterval") })
        XCTAssertTrue(logOutput.loggedMessages.contains { $0.contains("[warning]") && $0.contains("profilingMaxDuration") })
        XCTAssertTrue(logOutput.loggedMessages.contains { $0.contains("[warning]") && $0.contains("reportingThreshold") })
    }

    func testInitWithDictionary_whenTimingsNonPositive_shouldApplyOptionRules() throws {
        for value in [0.0, -0.001, -1.0] {
            // -- Arrange --
            let dictionary: [String: Any] = ["dsn": NSNull(), "hangs": [
                "profilingThreshold": value,
                "profilingSampleInterval": value,
                "reportingThreshold": value,
                "profilingMaxDuration": value
            ]]

            // -- Act --
            let hangs = try Options(dictionary: dictionary).experimental.hangs

            // -- Assert --
            XCTAssertEqual(hangs.profilingThreshold, .seconds(0))
            XCTAssertEqual(hangs.profilingSampleInterval, .milliseconds(50))
            XCTAssertEqual(hangs.reportingThreshold, .seconds(0))
            XCTAssertEqual(hangs.profilingMaxDuration, .seconds(10))
        }
    }

    func testInitWithDictionary_whenTimingsNonFinite_shouldPreserveDefaults() throws {
        for value in [Double.nan, .infinity, -.infinity] {
            // -- Arrange --
            let dictionary: [String: Any] = ["dsn": NSNull(), "hangs": [
                "profilingThreshold": value,
                "profilingSampleInterval": value,
                "reportingThreshold": value,
                "profilingMaxDuration": value
            ]]

            // -- Act --
            let hangs = try Options(dictionary: dictionary).experimental.hangs

            // -- Assert --
            XCTAssertEqual(hangs.profilingThreshold, .milliseconds(250))
            XCTAssertEqual(hangs.profilingSampleInterval, .milliseconds(50))
            XCTAssertEqual(hangs.reportingThreshold, .seconds(1))
            XCTAssertEqual(hangs.profilingMaxDuration, .seconds(10))
        }
    }

    func testApply_whenTimingsNonFinite_shouldPreserveConfiguredValues() {
        // -- Arrange --
        let hangs = SentryHangOptions()
        hangs.profilingThreshold = .milliseconds(400)
        hangs.profilingSampleInterval = .milliseconds(25)
        hangs.reportingThreshold = .seconds(2)
        hangs.profilingMaxDuration = .seconds(5)

        // -- Act --
        hangs.apply(optionsDictionary: ["hangs": [
            "profilingThreshold": Double.nan,
            "profilingSampleInterval": Double.infinity,
            "reportingThreshold": -Double.infinity,
            "profilingMaxDuration": Double.nan
        ]])

        // -- Assert --
        XCTAssertEqual(hangs.profilingThreshold, .milliseconds(400))
        XCTAssertEqual(hangs.profilingSampleInterval, .milliseconds(25))
        XCTAssertEqual(hangs.reportingThreshold, .seconds(2))
        XCTAssertEqual(hangs.profilingMaxDuration, .seconds(5))
    }

    func testDuration_whenConstructedWithFractionalUnits_shouldConvertToSeconds() {
        // -- Arrange --
        let cases: [(SentryDuration, TimeInterval)] = [
            (.milliseconds(12.5), 0.0125),
            (.milliseconds(1_500), 1.5),
            (.seconds(0.125), 0.125),
            (.seconds(2), 2)
        ]

        for (duration, expected) in cases {
            // -- Assert --
            XCTAssertEqual(duration.timeInterval, expected, accuracy: 0.000001)
        }
    }

    func testInitWithDictionary_whenHangsConfigured_shouldConvertNumericSeconds() throws {
        // -- Arrange --
        let dictionary: [String: Any] = [
            "dsn": NSNull(),
            "hangs": [
                "enableV3": true,
                "profilingThreshold": 0.375,
                "profilingSampleInterval": 0.025,
                "reportingThreshold": 2,
                "profilingMaxDuration": 12.5
            ]
        ]

        // -- Act --
        let options = try Options(dictionary: dictionary)

        // -- Assert --
        #if !SDK_V10
        XCTAssertTrue(options.experimental.hangs.enableV3)
        #endif
        XCTAssertEqual(options.experimental.hangs.profilingThreshold.timeInterval, 0.375)
        XCTAssertEqual(options.experimental.hangs.profilingSampleInterval.timeInterval, 0.025)
        XCTAssertEqual(options.experimental.hangs.reportingThreshold.timeInterval, 2)
        XCTAssertEqual(options.experimental.hangs.profilingMaxDuration.timeInterval, 12.5)
    }

    func testInitWithDictionary_whenHangsAbsentOrEmpty_shouldPreserveDefaults() throws {
        // -- Arrange --
        let dictionaries: [[String: Any]] = [
            ["dsn": NSNull()],
            ["dsn": NSNull(), "hangs": [:]],
            ["dsn": NSNull(), "hangs": NSNull()],
            ["dsn": NSNull(), "hangs": "invalid"]
        ]

        for dictionary in dictionaries {
            // -- Act --
            let options = try Options(dictionary: dictionary)

            // -- Assert --
            XCTAssertEqual(options.experimental.hangs.profilingThreshold.timeInterval, 0.25)
            XCTAssertEqual(options.experimental.hangs.profilingSampleInterval.timeInterval, 0.05)
            XCTAssertEqual(options.experimental.hangs.reportingThreshold.timeInterval, 1)
            XCTAssertEqual(options.experimental.hangs.profilingMaxDuration.timeInterval, 10)
        }
    }

    func testInitWithDictionary_whenTimingTypesInvalid_shouldPreserveDefaults() throws {
        // -- Arrange --
        let dictionary: [String: Any] = [
            "dsn": NSNull(),
            "hangs": [
                "profilingThreshold": "0.5",
                "profilingSampleInterval": true,
                "reportingThreshold": NSNull(),
                "profilingMaxDuration": []
            ]
        ]

        // -- Act --
        let options = try Options(dictionary: dictionary)

        // -- Assert --
        XCTAssertEqual(options.experimental.hangs.profilingThreshold.timeInterval, 0.25)
        XCTAssertEqual(options.experimental.hangs.profilingSampleInterval.timeInterval, 0.05)
        XCTAssertEqual(options.experimental.hangs.reportingThreshold.timeInterval, 1)
        XCTAssertEqual(options.experimental.hangs.profilingMaxDuration.timeInterval, 10)
    }

    func testInitWithDictionary_whenCallbackSerialized_shouldNotSetCallback() throws {
        // -- Arrange --
        let dictionary: [String: Any] = ["dsn": NSNull(), "hangs": ["beforeSendHang": "callback"]]

        // -- Act --
        let options = try Options(dictionary: dictionary)

        // -- Assert --
        XCTAssertNil(options.experimental.hangs.beforeSendHang)
    }
}
