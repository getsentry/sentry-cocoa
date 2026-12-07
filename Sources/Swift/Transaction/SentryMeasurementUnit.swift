import Foundation

/// The unit of measurement of a metric value.
///
/// Units augment metric values by giving them a magnitude and semantics. Duration, information,
/// and fraction units are available as subclasses. Sentry formats these units when displaying
/// custom measurements.
@objc(SentryMeasurementUnit)
@objcMembers
public class MeasurementUnit: NSObject, NSCopying {

    /// The string representation of the measurement unit.
    public private(set) var unit: String = ""

    @available(*, unavailable)
    private override init() {
        fatalError("Use init(unit:)")
    }

    /// Creates a measurement unit with a custom unit string.
    ///
    /// - Parameter unit: A custom unit without built-in conversion in Sentry.
    public init(unit: String) {
        self.unit = unit
        super.init()
    }

    /// Untyped value without a unit.
    public class var none: MeasurementUnit {
        MeasurementUnitDuration(unit: "")
    }

    /// Returns a copy with the same unit string.
    public func copy(with zone: NSZone? = nil) -> Any {
        MeasurementUnit(unit: unit)
    }
}

/// Time duration units.
@objc(SentryMeasurementUnitDuration)
@objcMembers
public class MeasurementUnitDuration: MeasurementUnit {

    /// Nanosecond, 10^-9 seconds.
    public class var nanosecond: MeasurementUnitDuration {
        MeasurementUnitDuration(unit: "nanosecond")
    }

    /// Microsecond, 10^-6 seconds.
    public class var microsecond: MeasurementUnitDuration {
        MeasurementUnitDuration(unit: "microsecond")
    }

    /// Millisecond, 10^-3 seconds.
    public class var millisecond: MeasurementUnitDuration {
        MeasurementUnitDuration(unit: "millisecond")
    }

    /// Full second.
    public class var second: MeasurementUnitDuration {
        MeasurementUnitDuration(unit: "second")
    }

    /// Minute, 60 seconds.
    public class var minute: MeasurementUnitDuration {
        MeasurementUnitDuration(unit: "minute")
    }

    /// Hour, 3600 seconds.
    public class var hour: MeasurementUnitDuration {
        MeasurementUnitDuration(unit: "hour")
    }

    /// Day, 86,400 seconds.
    public class var day: MeasurementUnitDuration {
        MeasurementUnitDuration(unit: "day")
    }

    /// Week, 604,800 seconds.
    public class var week: MeasurementUnitDuration {
        MeasurementUnitDuration(unit: "week")
    }

    /// Returns a copy of this duration unit.
    public override func copy(with zone: NSZone? = nil) -> Any {
        MeasurementUnitDuration(unit: unit)
    }
}

/// Size of information units derived from bytes.
///
/// See [Units of information](https://en.wikipedia.org/wiki/Units_of_information).
@objc(SentryMeasurementUnitInformation)
@objcMembers
public class MeasurementUnitInformation: MeasurementUnit {

    /// Bit, corresponding to 1/8 of a byte.
    public class var bit: MeasurementUnitInformation {
        MeasurementUnitInformation(unit: "bit")
    }

    /// Byte.
    public class var byte: MeasurementUnitInformation {
        MeasurementUnitInformation(unit: "byte")
    }

    /// Kilobyte, 10^3 bytes.
    public class var kilobyte: MeasurementUnitInformation {
        MeasurementUnitInformation(unit: "kilobyte")
    }

    /// Kibibyte, 2^10 bytes.
    public class var kibibyte: MeasurementUnitInformation {
        MeasurementUnitInformation(unit: "kibibyte")
    }

    /// Megabyte, 10^6 bytes.
    public class var megabyte: MeasurementUnitInformation {
        MeasurementUnitInformation(unit: "megabyte")
    }

    /// Mebibyte, 2^20 bytes.
    public class var mebibyte: MeasurementUnitInformation {
        MeasurementUnitInformation(unit: "mebibyte")
    }

    /// Gigabyte, 10^9 bytes.
    public class var gigabyte: MeasurementUnitInformation {
        MeasurementUnitInformation(unit: "gigabyte")
    }

    /// Gibibyte, 2^30 bytes.
    public class var gibibyte: MeasurementUnitInformation {
        MeasurementUnitInformation(unit: "gibibyte")
    }

    /// Terabyte, 10^12 bytes.
    public class var terabyte: MeasurementUnitInformation {
        MeasurementUnitInformation(unit: "terabyte")
    }

    /// Tebibyte, 2^40 bytes.
    public class var tebibyte: MeasurementUnitInformation {
        MeasurementUnitInformation(unit: "tebibyte")
    }

    /// Petabyte, 10^15 bytes.
    public class var petabyte: MeasurementUnitInformation {
        MeasurementUnitInformation(unit: "petabyte")
    }

    /// Pebibyte, 2^50 bytes.
    public class var pebibyte: MeasurementUnitInformation {
        MeasurementUnitInformation(unit: "pebibyte")
    }

    /// Exabyte, 10^18 bytes.
    public class var exabyte: MeasurementUnitInformation {
        MeasurementUnitInformation(unit: "exabyte")
    }

    /// Exbibyte, 2^60 bytes.
    public class var exbibyte: MeasurementUnitInformation {
        MeasurementUnitInformation(unit: "exbibyte")
    }

    /// Returns a copy of this information unit.
    public override func copy(with zone: NSZone? = nil) -> Any {
        MeasurementUnitInformation(unit: unit)
    }
}

/// Units of fraction.
@objc(SentryMeasurementUnitFraction)
@objcMembers
public class MeasurementUnitFraction: MeasurementUnit {

    /// Floating point fraction of 1.
    public class var ratio: MeasurementUnitFraction {
        MeasurementUnitFraction(unit: "ratio")
    }

    /// Ratio expressed as a fraction of 100. 100% equals a ratio of 1.0.
    public class var percent: MeasurementUnitFraction {
        MeasurementUnitFraction(unit: "percent")
    }

    /// Returns a copy of this fraction unit.
    public override func copy(with zone: NSZone? = nil) -> Any {
        MeasurementUnitFraction(unit: unit)
    }
}
