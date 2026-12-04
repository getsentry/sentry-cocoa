import Foundation

/// A configuration-focused polyfill for Swift's `Duration`, retaining attosecond precision.
///
/// Integer factories preserve exact values. Floating-point factories round to the nearest
/// attosecond, matching Swift's `Duration`. Invalid or overflowing inputs are logged and return
/// zero instead of trapping, so configuration cannot crash the host application.
public struct SentryDuration: Sendable, Hashable, Comparable {
    // Like Swift's Duration, store a signed 128-bit count of attoseconds. Full-width arithmetic
    // keeps this representation available without depending on the newer Int128 runtime APIs.
    private let high: Int64
    private let low: UInt64

    private static let attosecondsPerSecond: UInt64 = 1_000_000_000_000_000_000
    private static let attosecondsPerMillisecond: UInt64 = 1_000_000_000_000_000

    /// The signed seconds and subsecond attoseconds, normalized like Swift's `Duration.components`.
    /// The attoseconds component has a magnitude less than one second.
    /// If the seconds component cannot fit in Int64, logs the failure and returns zero components.
    public var components: (seconds: Int64, attoseconds: Int64) {
        let magnitude = magnitude
        guard magnitude.high < Self.attosecondsPerSecond else {
            SentrySDKLog.warning("Duration components exceed the Int64 seconds range")
            return (0, 0)
        }
        let (seconds, attoseconds) = Self.attosecondsPerSecond.dividingFullWidth(magnitude)
        let limit = UInt64(Int64.max) + (high < 0 ? 1 : 0)
        guard seconds <= limit else {
            SentrySDKLog.warning("Duration components exceed the Int64 seconds range")
            return (0, 0)
        }
        if high < 0 {
            return (Int64(bitPattern: 0 &- seconds), -Int64(attoseconds))
        }
        return (Int64(seconds), Int64(attoseconds))
    }

    /// A floating-point conversion to seconds for APIs accepting `TimeInterval`.
    /// This conversion can round. The duration itself retains integer attosecond precision.
    public var timeInterval: TimeInterval {
        let magnitude = magnitude
        let seconds = (Double(magnitude.high) * 0x1p64 + Double(magnitude.low)) / Double(Self.attosecondsPerSecond)
        return high < 0 ? -seconds : seconds
    }

    /// Creates a duration by adding attoseconds to seconds, with the same component semantics as
    /// Swift's `Duration.init(secondsComponent:attosecondsComponent:)`.
    public init(secondsComponent: Int64, attosecondsComponent: Int64) {
        let seconds = Self.seconds(secondsComponent)
        let (low, carry) = seconds.low.addingReportingOverflow(UInt64(bitPattern: attosecondsComponent))
        // Both Int64 components fit in the 128-bit result. Only the low-word carry wraps.
        let high = seconds.high &+ (attosecondsComponent < 0 ? -1 : 0) &+ (carry ? 1 : 0)
        self.init(high: high, low: low)
    }

    /// Creates an exact duration from an integer number of seconds.
    public static func seconds<T: BinaryInteger>(_ value: T) -> SentryDuration {
        SentryDuration(value, scale: attosecondsPerSecond)
    }

    /// Creates a duration from seconds, rounded to the nearest attosecond.
    public static func seconds(_ value: Double) -> SentryDuration {
        SentryDuration(value, scale: attosecondsPerSecond)
    }

    /// Creates an exact duration from an integer number of milliseconds.
    public static func milliseconds<T: BinaryInteger>(_ value: T) -> SentryDuration {
        SentryDuration(value, scale: attosecondsPerMillisecond)
    }

    /// Creates a duration from milliseconds, rounded to the nearest attosecond.
    public static func milliseconds(_ value: Double) -> SentryDuration {
        SentryDuration(value, scale: attosecondsPerMillisecond)
    }

    /// Compares durations without converting to floating-point seconds.
    public static func < (lhs: SentryDuration, rhs: SentryDuration) -> Bool {
        lhs.high == rhs.high ? lhs.low < rhs.low : lhs.high < rhs.high
    }

    private init(high: Int64, low: UInt64) {
        self.high = high
        self.low = low
    }

    private init<T: BinaryInteger>(_ value: T, scale: UInt64) {
        guard let high = UInt64(exactly: value.magnitude >> 64) else {
            self = Self.invalidValue()
            return
        }
        self.init(magnitudeHigh: high, low: UInt64(truncatingIfNeeded: value.magnitude),
                  scale: scale, fractionalAttoseconds: 0, negative: value < 0)
    }

    private init(_ value: Double, scale: UInt64) {
        guard value.isFinite else {
            self = Self.invalidValue()
            return
        }
        // Match Swift's split before scaling so exact integral inputs are never rounded.
        let integral = value.rounded(.towardZero)
        let high = (integral.magnitude / 0x1p64).rounded(.towardZero)
        guard let highWord = UInt64(exactly: high),
              let lowWord = UInt64(exactly: integral.magnitude - high * 0x1p64),
              let fraction = UInt64(exactly: ((value - integral).magnitude * Double(scale)).rounded()) else {
            self = Self.invalidValue()
            return
        }
        self.init(magnitudeHigh: highWord, low: lowWord, scale: scale,
                  fractionalAttoseconds: fraction, negative: value < 0)
    }

    private init(magnitudeHigh: UInt64, low: UInt64, scale: UInt64, fractionalAttoseconds: UInt64, negative: Bool) {
        let lowProduct = low.multipliedFullWidth(by: scale)
        let highProduct = magnitudeHigh.multipliedReportingOverflow(by: scale)
        let (scaledHigh, productOverflow) = highProduct.partialValue.addingReportingOverflow(lowProduct.high)
        let (resultLow, carry) = lowProduct.low.addingReportingOverflow(fractionalAttoseconds)
        let (resultHigh, carryOverflow) = scaledHigh.addingReportingOverflow(carry ? 1 : 0)
        let signBit: UInt64 = 1 << 63
        guard !highProduct.overflow, !productOverflow, !carryOverflow,
              resultHigh < signBit || (negative && resultHigh == signBit && resultLow == 0) else {
            self = Self.invalidValue()
            return
        }
        if negative {
            let (negatedLow, carry) = (~resultLow).addingReportingOverflow(1)
            self.init(high: Int64(bitPattern: ~resultHigh &+ (carry ? 1 : 0)), low: negatedLow)
        } else {
            self.init(high: Int64(resultHigh), low: resultLow)
        }
    }

    private var magnitude: (high: UInt64, low: UInt64) {
        guard high < 0 else { return (UInt64(high), low) }
        let (negatedLow, carry) = (~low).addingReportingOverflow(1)
        return (~UInt64(bitPattern: high) &+ (carry ? 1 : 0), negatedLow)
    }

    private static func invalidValue() -> SentryDuration {
        SentrySDKLog.warning("Duration is not finite or exceeds the signed 128-bit attosecond range; using zero")
        return SentryDuration(high: 0, low: 0)
    }
}
