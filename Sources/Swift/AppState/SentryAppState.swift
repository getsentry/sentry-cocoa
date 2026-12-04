// swiftlint:disable missing_docs
internal import _SentryPrivate
import Foundation

@objcMembers @_spi(Private) public class SentryAppState: NSObject {
    
    public private(set) var releaseName: String?
    public private(set) var osVersion: String
    public private(set) var vendorId: String?
    public private(set) var isDebugging: Bool
    
    /// The boot time of the system rounded down to seconds. As the precision of the serialization is
    /// only milliseconds and a precision of seconds is enough we round down to seconds. With this we
    /// avoid getting different dates before and after serialization.
    ///
    /// - warning: We must not send this information off device because Apple forbids that.
    /// We are allowed send the amount of time that has elapsed between events that occurred within the
    /// app though. For more information see
    /// https://developer.apple.com/documentation/bundleresources/privacy_manifest_files/describing_use_of_required_reason_api#4278394.
    public private(set) var systemBootTimestamp: Date

    /// The ID of the run this app state describes, see `SentryCurrentRun`. It links a watchdog
    /// termination detected from this app state to the reports of other event sources, such as
    /// MetricKit, that describe the same run. `nil` for app states written before the SDK had a
    /// run ID.
    @nonobjc public private(set) var runId: SentryCurrentRun.ID?
    public var isActive: Bool
    public var wasTerminated: Bool
    #if !SDK_V10
    public var isANROngoing: Bool
    #endif
    public var isSDKRunning: Bool
    @nonobjc let hasExplicitSDKRunningState: Bool

    public init(releaseName: String?, osVersion: String, vendorId: String?, isDebugging: Bool, systemBootTimestamp: Date, runId: SentryCurrentRun.ID? = nil) {
        self.releaseName = releaseName
        self.osVersion = osVersion
        self.vendorId = vendorId
        self.isDebugging = isDebugging
        self.runId = runId
        
        // Round down to seconds as the precision of the serialization of the date is only
        // milliseconds. With this we avoid getting different dates before and after serialization.
        let interval = round(systemBootTimestamp.timeIntervalSince1970)
        self.systemBootTimestamp = Date(timeIntervalSince1970: interval)
        
        self.isActive = false
        self.wasTerminated = false
        #if !SDK_V10
        self.isANROngoing = false
        #endif
        self.isSDKRunning = true
        self.hasExplicitSDKRunningState = true
        
        super.init()
    }
    
    // swiftlint:disable cyclomatic_complexity
    @objc(initWithJSONObject:)
    public init?(jsonObject: [String: Any]) {
        if let releaseName = jsonObject["release_name"], !(releaseName is String) { return nil }
        releaseName = jsonObject["release_name"] as? String
        
        // Validate and extract osVersion
        guard let osVersion = jsonObject["os_version"] as? String else {
            return nil
        }
        self.osVersion = osVersion
        
        // macOS has no identifier for vendor. UIKit watchdog inference requires it.
        vendorId = jsonObject["vendor_id"] as? String
        #if os(macOS)
        guard vendorId != nil || jsonObject["vendor_id"] == nil else { return nil }
        #else
        guard vendorId != nil else { return nil }
        #endif
        
        // Validate and extract isDebugging
        guard let isDebugging = jsonObject["is_debugging"] as? Bool else {
            return nil
        }
        self.isDebugging = isDebugging
        
        // Validate and extract systemBootTimestamp
        guard let systemBoot = jsonObject["system_boot_timestamp"] as? String,
              let systemBootTimestamp = sentry_fromIso8601String(systemBoot) else {
            return nil
        }
        self.systemBootTimestamp = systemBootTimestamp

        // The run ID was added later, so app states without one are still valid.
        if let runId = jsonObject["run_id"] {
            guard let rawValue = runId as? String else { return nil }
            self.runId = SentryCurrentRun.ID(rawValue: rawValue)
        }

        // Validate and extract isActive
        guard let isActive = jsonObject["is_active"] as? Bool else {
            return nil
        }
        self.isActive = isActive
        
        // Validate and extract wasTerminated
        guard let wasTerminated = jsonObject["was_terminated"] as? Bool else {
            return nil
        }
        self.wasTerminated = wasTerminated
        
        #if !SDK_V10
        // Validate and extract isANROngoing
        guard let isANROngoing = jsonObject["is_anr_ongoing"] as? Bool else {
            return nil
        }
        self.isANROngoing = isANROngoing
        #endif
        
        // Preserve the legacy default without treating it as evidence for V3 inference.
        let persistedSDKRunning = jsonObject["is_sdk_running"] as? Bool
        isSDKRunning = persistedSDKRunning ?? true
        hasExplicitSDKRunningState = persistedSDKRunning != nil
        
        super.init()
    }
    // swiftlint:enable cyclomatic_complexity
    
    @objc public func serialize() -> [String: Any] {
        var data: [String: Any] = [:]
        
        if let releaseName = self.releaseName {
            data["release_name"] = releaseName
        }
        data["os_version"] = self.osVersion
        if let vendorId = self.vendorId {
            data["vendor_id"] = vendorId
        }
        data["is_debugging"] = NSNumber(value: self.isDebugging)
        data["system_boot_timestamp"] = sentry_toIso8601String(self.systemBootTimestamp)
        if let runId = self.runId {
            data["run_id"] = runId.rawValue
        }
        data["is_active"] = NSNumber(value: self.isActive)
        data["was_terminated"] = NSNumber(value: self.wasTerminated)
        #if !SDK_V10
        data["is_anr_ongoing"] = NSNumber(value: self.isANROngoing)
        #endif
        data["is_sdk_running"] = NSNumber(value: self.isSDKRunning)
        
        return data
    }
}
#if !SDK_V10
extension SentryAppState: SentrySerializable { }
#endif
// swiftlint:enable missing_docs
