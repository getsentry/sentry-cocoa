#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import XCTest

final class SentryDurationTests: XCTestCase {
    func testMilliseconds_whenIntegral_shouldPreserveExactAttoseconds() {
        // -- Arrange --
        let milliseconds: Int64 = 9_007_199_254_740_993

        // -- Act --
        let duration = SentryDuration.milliseconds(milliseconds)

        // -- Assert --
        XCTAssertEqual(duration.components.seconds, 9_007_199_254_740)
        XCTAssertEqual(duration.components.attoseconds, 993_000_000_000_000_000)
    }

    func testSeconds_whenInt64Limits_shouldPreserveExactSeconds() {
        for seconds in [Int64.min, Int64.max] {
            // -- Act --
            let duration = SentryDuration.seconds(seconds)

            // -- Assert --
            XCTAssertEqual(duration.components.seconds, seconds)
            XCTAssertEqual(duration.components.attoseconds, 0)
        }
    }

    func testFactories_whenFloatingPoint_shouldMatchNativeRounding() throws {
        guard #available(iOS 16, macOS 13, tvOS 16, watchOS 9, *) else {
            throw XCTSkip("Native Duration is unavailable for parity comparison")
        }
        // -- Arrange --
        let values: [Double] = [
            0, -0.0, 0.1, -0.1, 1.0000000000000002,
            12.5, -12.5, 88.3, -88.3, 999_999_999.1234567,
            0.0000000000000000005, -0.0000000000000000005
        ]

        for value in values {
            // -- Act --
            let seconds = SentryDuration.seconds(value).components
            let milliseconds = SentryDuration.milliseconds(value).components

            // -- Assert --
            XCTAssertEqual(seconds.seconds, Duration.seconds(value).components.seconds, "\(value)")
            XCTAssertEqual(seconds.attoseconds, Duration.seconds(value).components.attoseconds, "\(value)")
            XCTAssertEqual(milliseconds.seconds, Duration.milliseconds(value).components.seconds, "\(value)")
            XCTAssertEqual(milliseconds.attoseconds, Duration.milliseconds(value).components.attoseconds, "\(value)")
        }
    }

    func testComponents_whenSignsDifferOrFractionExceedsSecond_shouldNormalize() throws {
        guard #available(iOS 16, macOS 13, tvOS 16, watchOS 9, *) else {
            throw XCTSkip("Native Duration is unavailable for parity comparison")
        }
        // -- Arrange --
        let cases: [(Int64, Int64)] = [
            (1, -1), (-1, 1), (3, -1_250_000_000_000_000_000),
            (-3, 1_250_000_000_000_000_000), (0, Int64.max), (0, Int64.min),
            (Int64.max, -1), (Int64.min, 1)
        ]

        for (seconds, attoseconds) in cases {
            // -- Act --
            let duration = SentryDuration(secondsComponent: seconds, attosecondsComponent: attoseconds)
            let native = Duration(secondsComponent: seconds, attosecondsComponent: attoseconds)

            // -- Assert --
            XCTAssertEqual(duration.components.seconds, native.components.seconds)
            XCTAssertEqual(duration.components.attoseconds, native.components.attoseconds)
        }
    }

    func testValueSemantics_whenUnitsDiffer_shouldCompareAndHashByDuration() {
        // -- Arrange --
        let second = SentryDuration.seconds(1)
        let milliseconds = SentryDuration.milliseconds(1_000)
        let subsecond = SentryDuration(secondsComponent: 1, attosecondsComponent: -1)

        // -- Assert --
        XCTAssertEqual(second, milliseconds)
        XCTAssertEqual(Set([second, milliseconds]).count, 1)
        XCTAssertLessThan(subsecond, second)
        XCTAssertLessThan(SentryDuration.milliseconds(-1), SentryDuration.seconds(0))
        XCTAssertLessThan(SentryDuration.seconds(-2), SentryDuration.seconds(-1))
        XCTAssertLessThan(SentryDuration.seconds(Int64.max), SentryDuration.seconds(UInt64.max))
    }

    func testTimeInterval_whenFractionalNegativeOrLarge_shouldConvertToSeconds() {
        // -- Arrange --
        let cases: [(SentryDuration, Double)] = [
            (.milliseconds(12.5), 0.0125), (.seconds(0.125), 0.125),
            (.milliseconds(-50), -0.05), (.seconds(20), 20),
            (.seconds(-20), -20), (.seconds(UInt64.max), Double(UInt64.max))
        ]

        for (duration, expected) in cases {
            // -- Assert --
            XCTAssertEqual(duration.timeInterval, expected)
        }
    }

    func testIntegerMilliseconds_whenAtBoundaries_shouldMatchNativeComponents() throws {
        guard #available(iOS 16, macOS 13, tvOS 16, watchOS 9, *) else {
            throw XCTSkip("Native Duration is unavailable for parity comparison")
        }
        for value in [Int64.min, -1, 0, 1, Int64.max] {
            // -- Act --
            let actual = SentryDuration.milliseconds(value).components
            let expected = Duration.milliseconds(value).components

            // -- Assert --
            XCTAssertEqual(actual.seconds, expected.seconds)
            XCTAssertEqual(actual.attoseconds, expected.attoseconds)
        }
        // -- Act --
        let actual = SentryDuration.milliseconds(UInt64.max).components
        let expected = Duration.milliseconds(UInt64.max).components

        // -- Assert --
        XCTAssertEqual(actual.seconds, expected.seconds)
        XCTAssertEqual(actual.attoseconds, expected.attoseconds)
    }

    func testComponents_whenSecondsExceedInt64_shouldReturnZeroWithoutTrapping() {
        // -- Arrange --
        let durations = [SentryDuration.seconds(UInt64.max), SentryDuration.seconds(1e20)]

        for duration in durations {
            // -- Assert --
            XCTAssertEqual(duration.components.seconds, 0)
            XCTAssertEqual(duration.components.attoseconds, 0)
            XCTAssertGreaterThan(duration.timeInterval, 0)
        }
    }

    func testMilliseconds_whenLargeButRepresentable_shouldPreserveComponents() {
        // -- Arrange --
        let cases: [(Double, Int64)] = [(1e21, 1_000_000_000_000_000_000), (-1e21, -1_000_000_000_000_000_000)]

        for (milliseconds, seconds) in cases {
            // -- Act --
            let duration = SentryDuration.milliseconds(milliseconds)

            // -- Assert --
            XCTAssertEqual(duration.components.seconds, seconds)
            XCTAssertEqual(duration.components.attoseconds, 0)
        }
    }

    func testFactories_whenFloatingPointStraddlesStorageLimit_shouldRejectOnlyOverflow() {
        // -- Arrange --
        // For both scales the division rounds up to the first Double outside the storage range.
        let cases: [(firstOverflow: Double, make: (Double) -> SentryDuration)] = [
            (0x1p127 / 1e18, SentryDuration.seconds),
            (0x1p127 / 1e15, SentryDuration.milliseconds)
        ]
        let zero = SentryDuration.seconds(0)

        for (firstOverflow, make) in cases {
            // -- Act and Assert --
            XCTAssertGreaterThan(make(firstOverflow.nextDown), zero)
            XCTAssertLessThan(make(-firstOverflow.nextDown), zero)
            XCTAssertEqual(make(firstOverflow), zero)
            XCTAssertEqual(make(-firstOverflow), zero)
        }
    }

    #if compiler(>=6.0)
    func testFactories_whenWideIntegersStraddleStorageLimit_shouldPreserveRepresentableValues() throws {
        guard #available(iOS 18, macOS 15, tvOS 18, watchOS 11, visionOS 2, *) else {
            throw XCTSkip("128-bit integers are unavailable")
        }
        // -- Arrange --
        let cases: [(lastWholeUnit: Int128, make: (Int128) -> SentryDuration)] = [
            (Int128.max / 1_000_000_000_000_000_000, SentryDuration.seconds),
            (Int128.max / 1_000_000_000_000_000, SentryDuration.milliseconds)
        ]
        let zero = SentryDuration.seconds(0)

        for (lastWholeUnit, make) in cases {
            // -- Act and Assert --
            XCTAssertGreaterThan(make(lastWholeUnit), make(lastWholeUnit - 1))
            XCTAssertLessThan(make(-lastWholeUnit), make(-(lastWholeUnit - 1)))
            XCTAssertEqual(make(lastWholeUnit + 1), zero)
            XCTAssertEqual(make(-lastWholeUnit - 1), zero)
        }
    }

    func testFactories_whenWideIntegerScalingOverflows_shouldReturnZeroWithoutTrapping() throws {
        guard #available(iOS 18, macOS 15, tvOS 18, watchOS 11, visionOS 2, *) else {
            throw XCTSkip("128-bit integers are unavailable")
        }
        // -- Arrange --
        let zero = SentryDuration.seconds(0)

        // -- Act and Assert --
        XCTAssertEqual(SentryDuration.seconds(UInt128.max), zero)
        XCTAssertEqual(SentryDuration.milliseconds(UInt128.max), zero)
        XCTAssertEqual(SentryDuration.seconds(Int128.min), zero)
        XCTAssertEqual(SentryDuration.milliseconds(Int128.min), zero)
    }
    #endif

    func testConversions_whenReturningZeroForInvalidValues_shouldEmitWarnings() {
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

        // -- Act --
        let invalid = SentryDuration.seconds(.infinity)
        let overflow = SentryDuration.seconds(1e24)
        let components = [SentryDuration.seconds(UInt64.max).components, SentryDuration.seconds(-1e20).components]

        // -- Assert --
        XCTAssertEqual(invalid, .seconds(0))
        XCTAssertEqual(overflow, .seconds(0))
        XCTAssertEqual(components.map(\.seconds), [0, 0])
        XCTAssertEqual(components.map(\.attoseconds), [0, 0])
        let warnings = logOutput.loggedMessages.filter { $0.contains("[warning]") }
        XCTAssertEqual(warnings.filter { $0.contains("exceeds the signed 128-bit attosecond range") }.count, 2)
        XCTAssertEqual(warnings.filter { $0.contains("components exceed the Int64 seconds range") }.count, 2)
    }

    func testFactories_whenNonFiniteOrOverflowing_shouldReturnZeroWithoutTrapping() {
        // -- Arrange --
        let values: [Double] = [.nan, .infinity, -.infinity, .greatestFiniteMagnitude, 1e24, -1e24]

        for value in values {
            // -- Assert --
            XCTAssertEqual(SentryDuration.seconds(value), .seconds(0))
            XCTAssertEqual(SentryDuration.milliseconds(value), .seconds(0))
        }
    }
}
