import Foundation

/// Experimental options for run-loop-based App Hangs V3 tracking.
///
/// Configure these options before starting the SDK. Timings are independent of the legacy
/// `appHangTimeoutInterval` option. Objective-C consumers use `SentryObjCExperimentalOptions.hangs`.
///
/// Configure native durations with explicit units:
/// ```swift
/// options.experimental.hangs.profilingThreshold = .milliseconds(250)
/// options.experimental.hangs.reportingThreshold = .seconds(1)
/// options.experimental.hangs.beforeSendHang = { event, hint in
///     // Return nil to drop a report. Attachments are available through hint.attachments.
///     return event
/// }
/// ```
///
/// Hybrid SDKs pass timing values as numeric seconds through `Options(dictionary:)`:
/// ```swift
/// let dictionary: [String: Any] = [
///     "hangs": [
///         "profilingThreshold": 0.25,
///         "profilingSampleInterval": 0.05,
///         "reportingThreshold": 1,
///         "profilingMaxDuration": 10
///     ]
/// ]
/// ```
/// The nested dictionary also accepts `enableV3` in v9 only. A hybrid bridge can inject a Swift closure
/// or a native Objective-C block under the top-level `beforeSendHang` key. Non-finite
/// timing values emit a warning and are ignored, preserving the configured values or defaults.
public final class SentryHangOptions {
    #if !SDK_V10
    /// Selects V3 exclusively instead of V1/V2, regardless of `enableAppHangTracking`.
    ///
    /// Defaults to `false`, leaving legacy hang tracking configuration in control. In v10, V3 is
    /// always enabled and this option is removed. Return `nil` from ``beforeSendHang`` to drop events.
    public var enableV3 = false
    #endif // !SDK_V10

    /// The delay before all-thread sampling begins. Defaults to `.milliseconds(250)`.
    /// Non-positive values are normalized to zero, starting sampling as soon as a delay is detected.
    public var profilingThreshold: SentryDuration = .milliseconds(250) {
        didSet {
            if profilingThreshold < .seconds(0) {
                profilingThreshold = .seconds(0)
            }
        }
    }

    /// The interval between all-thread snapshots. Defaults to `.milliseconds(50)`.
    /// Non-positive values emit a warning and restore the default.
    public var profilingSampleInterval: SentryDuration = .milliseconds(50) {
        didSet {
            guard profilingSampleInterval > .seconds(0) else {
                SentrySDKLog.warning("Invalid profilingSampleInterval. The value must be greater than zero. Using the default of 50 milliseconds.")
                profilingSampleInterval = .milliseconds(50)
                return
            }
        }
    }

    /// The minimum hang duration eligible for reporting. Defaults to `.seconds(1)`.
    /// Diagnostics are discarded when a delay recovers below this threshold.
    /// Non-positive values are normalized to zero, making every detected hang eligible for reporting.
    public var reportingThreshold: SentryDuration = .seconds(1) {
        didSet {
            if reportingThreshold < .seconds(0) {
                reportingThreshold = .seconds(0)
            }
        }
    }

    /// The maximum sampling duration, measured from sampling start. Defaults to `.seconds(10)`.
    /// Hang outcome tracking continues after sampling stops.
    /// Non-positive values emit a warning and restore the default. Profiling cannot be disabled.
    public var profilingMaxDuration: SentryDuration = .seconds(10) {
        didSet {
            guard profilingMaxDuration > .seconds(0) else {
                SentrySDKLog.warning("Invalid profilingMaxDuration. The value must be greater than zero. Using the default of 10 seconds.")
                profilingMaxDuration = .seconds(10)
                return
            }
        }
    }

    /// Filters fatal and non-fatal V3 hang reports before global event filtering.
    ///
    /// Use the hint to access and edit the report's attachments. Return an event to continue through
    /// the global `beforeSend` pipeline, or `nil` to drop the report without disabling detection or
    /// outcome tracking. Defaults to `nil`, retaining reports for global filtering.
    ///
    /// Hybrid bridges can supply a Swift closure or native block in the top-level options dictionary.
    /// Objective-C consumers use the equivalent block on `SentryObjCHangOptions`.
    public var beforeSendHang: ((Event, Hint) -> Event?)?

    /// Creates hang tracking options with default values.
    public init() { }

    /// Applies the hybrid callback and the timings in the nested `hangs` dictionary.
    func apply(optionsDictionary: [String: Any]) {
        if let callback: (Event, Hint) -> Event? = SentryDictionaryDecoder.callback(optionsDictionary, "beforeSendHang") {
            beforeSendHang = callback
        }

        guard let dictionary = SentryDictionaryDecoder.dictionary(optionsDictionary, "hangs") else {
            return
        }
        #if !SDK_V10
        if let enableV3 = SentryDictionaryDecoder.bool(dictionary, "enableV3") {
            self.enableV3 = enableV3
        }
        #endif // !SDK_V10
        if let value = duration(dictionary, "profilingThreshold") {
            profilingThreshold = value
        }
        if let value = duration(dictionary, "profilingSampleInterval") {
            profilingSampleInterval = value
        }
        if let value = duration(dictionary, "reportingThreshold") {
            reportingThreshold = value
        }
        if let value = duration(dictionary, "profilingMaxDuration") {
            profilingMaxDuration = value
        }
    }

    private func duration(_ dictionary: [String: Any], _ key: String) -> SentryDuration? {
        guard let number = dictionary[key] as? NSNumber, !SentryDictionaryDecoder.isBool(number) else {
            return nil
        }
        guard number.doubleValue.isFinite else {
            SentrySDKLog.warning("Invalid \(key). The duration must be finite. Ignoring this value.")
            return nil
        }
        return .seconds(number.doubleValue)
    }
}
