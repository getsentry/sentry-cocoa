import Foundation

/// The unit of measurement of a metric value.
///
/// Units augment metric values by giving them a magnitude and semantics. Duration, information,
/// and fraction units are available as subclasses. Sentry formats these units when displaying
/// custom measurements.
@objc(SentryMeasurementUnit)
@objcMembers
open class MeasurementUnit: NSObject, NSCopying {

    /// The string representation of the measurement unit.
    open private(set) var unit: String = ""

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
    open class var none: MeasurementUnit {
        MeasurementUnitDuration(unit: "")
    }

    /// Returns a copy with the same unit string.
    open func copy(with zone: NSZone? = nil) -> Any {
        MeasurementUnit(unit: unit)
    }
}

/// Time duration units.
@objc(SentryMeasurementUnitDuration)
@objcMembers
open class MeasurementUnitDuration: MeasurementUnit {

    /// Nanosecond, 10^-9 seconds.
    open class var nanosecond: MeasurementUnitDuration {
        MeasurementUnitDuration(unit: "nanosecond")
    }

    /// Microsecond, 10^-6 seconds.
    open class var microsecond: MeasurementUnitDuration {
        MeasurementUnitDuration(unit: "microsecond")
    }

    /// Millisecond, 10^-3 seconds.
    open class var millisecond: MeasurementUnitDuration {
        MeasurementUnitDuration(unit: "millisecond")
    }

    /// Full second.
    open class var second: MeasurementUnitDuration {
        MeasurementUnitDuration(unit: "second")
    }

    /// Minute, 60 seconds.
    open class var minute: MeasurementUnitDuration {
        MeasurementUnitDuration(unit: "minute")
    }

    /// Hour, 3600 seconds.
    open class var hour: MeasurementUnitDuration {
        MeasurementUnitDuration(unit: "hour")
    }

    /// Day, 86,400 seconds.
    open class var day: MeasurementUnitDuration {
        MeasurementUnitDuration(unit: "day")
    }

    /// Week, 604,800 seconds.
    open class var week: MeasurementUnitDuration {
        MeasurementUnitDuration(unit: "week")
    }

    /// Returns a copy of this duration unit.
    open override func copy(with zone: NSZone? = nil) -> Any {
        MeasurementUnitDuration(unit: unit)
    }
}

/// Size of information units derived from bytes.
///
/// See [Units of information](https://en.wikipedia.org/wiki/Units_of_information).
@objc(SentryMeasurementUnitInformation)
@objcMembers
open class MeasurementUnitInformation: MeasurementUnit {

    /// Bit, corresponding to 1/8 of a byte.
    open class var bit: MeasurementUnitInformation {
        MeasurementUnitInformation(unit: "bit")
    }

    /// Byte.
    open class var byte: MeasurementUnitInformation {
        MeasurementUnitInformation(unit: "byte")
    }

    /// Kilobyte, 10^3 bytes.
    open class var kilobyte: MeasurementUnitInformation {
        MeasurementUnitInformation(unit: "kilobyte")
    }

    /// Kibibyte, 2^10 bytes.
    open class var kibibyte: MeasurementUnitInformation {
        MeasurementUnitInformation(unit: "kibibyte")
    }

    /// Megabyte, 10^6 bytes.
    open class var megabyte: MeasurementUnitInformation {
        MeasurementUnitInformation(unit: "megabyte")
    }

    /// Mebibyte, 2^20 bytes.
    open class var mebibyte: MeasurementUnitInformation {
        MeasurementUnitInformation(unit: "mebibyte")
    }

    /// Gigabyte, 10^9 bytes.
    open class var gigabyte: MeasurementUnitInformation {
        MeasurementUnitInformation(unit: "gigabyte")
    }

    /// Gibibyte, 2^30 bytes.
    open class var gibibyte: MeasurementUnitInformation {
        MeasurementUnitInformation(unit: "gibibyte")
    }

    /// Terabyte, 10^12 bytes.
    open class var terabyte: MeasurementUnitInformation {
        MeasurementUnitInformation(unit: "terabyte")
    }

    /// Tebibyte, 2^40 bytes.
    open class var tebibyte: MeasurementUnitInformation {
        MeasurementUnitInformation(unit: "tebibyte")
    }

    /// Petabyte, 10^15 bytes.
    open class var petabyte: MeasurementUnitInformation {
        MeasurementUnitInformation(unit: "petabyte")
    }

    /// Pebibyte, 2^50 bytes.
    open class var pebibyte: MeasurementUnitInformation {
        MeasurementUnitInformation(unit: "pebibyte")
    }

    /// Exabyte, 10^18 bytes.
    open class var exabyte: MeasurementUnitInformation {
        MeasurementUnitInformation(unit: "exabyte")
    }

    /// Exbibyte, 2^60 bytes.
    open class var exbibyte: MeasurementUnitInformation {
        MeasurementUnitInformation(unit: "exbibyte")
    }

    /// Returns a copy of this information unit.
    open override func copy(with zone: NSZone? = nil) -> Any {
        MeasurementUnitInformation(unit: unit)
    }
}

/// Units of fraction.
@objc(SentryMeasurementUnitFraction)
@objcMembers
open class MeasurementUnitFraction: MeasurementUnit {

    /// Floating point fraction of 1.
    open class var ratio: MeasurementUnitFraction {
        MeasurementUnitFraction(unit: "ratio")
    }

    /// Ratio expressed as a fraction of 100. 100% equals a ratio of 1.0.
    open class var percent: MeasurementUnitFraction {
        MeasurementUnitFraction(unit: "percent")
    }

    /// Returns a copy of this fraction unit.
    open override func copy(with zone: NSZone? = nil) -> Any {
        MeasurementUnitFraction(unit: unit)
    }
}
