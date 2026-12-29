import Foundation

extension Contexts {
    /// Describes the device that sent an event.
    public struct Device: SentryContextEntry {

        enum Key: String {
            case family
            case model
            case modelId = "model_id"
            case architecture = "arch"
            case isSimulator = "simulator"
            case memorySize = "memory_size"
            case freeMemory = "free_memory"
            case usableMemory = "usable_memory"
            case batteryLevel = "battery_level"
            case isCharging = "charging"
            case isLowPowerModeEnabled = "low_power_mode"
            case thermalState = "thermal_state"
            case orientation
            case screenWidthPixels = "screen_width_pixels"
            case screenHeightPixels = "screen_height_pixels"
            case processorCount = "processor_count"
            case connectionType = "connection_type"
            case connectionEffectiveType = "connection_effective_type"
            case hingeStatus = "hinge_status"
            case isiOSAppOnMac = "ios_app_on_macos"
            case isMacCatalystApp = "mac_catalyst_app"
            case isiOSAppOnVisionOS = "ios_app_on_visionos"
        }

        /// The raw values, including keys without a typed property.
        public var dictionary: [String: Any]

        /// Creates the context from raw values.
        public init(_ dictionary: [String: Any] = [:]) {
            self.dictionary = dictionary
        }

        /// Device family, such as `iOS`.
        public var family: String? {
            get { dictionary.contextString(Key.family) }
            set { dictionary[Key.family.rawValue] = newValue }
        }

        /// Model of the device, such as `iPhone17,1`.
        public var model: String? {
            get { dictionary.contextString(Key.model) }
            set { dictionary[Key.model.rawValue] = newValue }
        }

        /// Internal hardware identifier of the model.
        public var modelId: String? {
            get { dictionary.contextString(Key.modelId) }
            set { dictionary[Key.modelId.rawValue] = newValue }
        }

        /// CPU architecture, such as `arm64e`.
        public var architecture: String? {
            get { dictionary.contextString(Key.architecture) }
            set { dictionary[Key.architecture.rawValue] = newValue }
        }

        /// Whether the app ran in a simulator.
        public var isSimulator: Bool? {
            get { dictionary.contextBool(Key.isSimulator) }
            set { dictionary[Key.isSimulator.rawValue] = newValue }
        }

        /// Total memory, in bytes.
        public var memorySize: UInt64? {
            get { dictionary.contextInteger(Key.memorySize) }
            set { dictionary[Key.memorySize.rawValue] = newValue.map { NSNumber(value: $0) } }
        }

        /// Free memory, in bytes.
        public var freeMemory: UInt64? {
            get { dictionary.contextInteger(Key.freeMemory) }
            set { dictionary[Key.freeMemory.rawValue] = newValue.map { NSNumber(value: $0) } }
        }

        /// Memory the system can use, in bytes.
        public var usableMemory: UInt64? {
            get { dictionary.contextInteger(Key.usableMemory) }
            set { dictionary[Key.usableMemory.rawValue] = newValue.map { NSNumber(value: $0) } }
        }

        /// Battery level in percent, from 0 to 100.
        public var batteryLevel: Double? {
            get { dictionary.contextDouble(Key.batteryLevel) }
            set {
                // Hybrid SDKs read this value as an integer, so store whole numbers as one.
                dictionary[Key.batteryLevel.rawValue] = newValue.map { level in
                    Int(exactly: level).map { NSNumber(value: $0) } ?? NSNumber(value: level)
                }
            }
        }

        /// Whether the device was charging.
        public var isCharging: Bool? {
            get { dictionary.contextBool(Key.isCharging) }
            set { dictionary[Key.isCharging.rawValue] = newValue }
        }

        /// Whether Low Power Mode was on.
        public var isLowPowerModeEnabled: Bool? {
            get { dictionary.contextBool(Key.isLowPowerModeEnabled) }
            set { dictionary[Key.isLowPowerModeEnabled.rawValue] = newValue }
        }

        /// Thermal state, such as `nominal`.
        public var thermalState: String? {
            get { dictionary.contextString(Key.thermalState) }
            set { dictionary[Key.thermalState.rawValue] = newValue }
        }

        /// Orientation, `portrait` or `landscape`.
        public var orientation: String? {
            get { dictionary.contextString(Key.orientation) }
            set { dictionary[Key.orientation.rawValue] = newValue }
        }

        /// Width of the screen, in pixels.
        public var screenWidthPixels: Int? {
            get { dictionary.contextInteger(Key.screenWidthPixels) }
            set { dictionary[Key.screenWidthPixels.rawValue] = newValue.map { NSNumber(value: $0) } }
        }

        /// Height of the screen, in pixels.
        public var screenHeightPixels: Int? {
            get { dictionary.contextInteger(Key.screenHeightPixels) }
            set { dictionary[Key.screenHeightPixels.rawValue] = newValue.map { NSNumber(value: $0) } }
        }

        /// Number of processor cores.
        public var processorCount: Int? {
            get { dictionary.contextInteger(Key.processorCount) }
            set { dictionary[Key.processorCount.rawValue] = newValue.map { NSNumber(value: $0) } }
        }

        /// Type of the network connection, such as `wifi`.
        public var connectionType: String? {
            get { dictionary.contextString(Key.connectionType) }
            set { dictionary[Key.connectionType.rawValue] = newValue }
        }

        /// Effective type of a cellular connection, such as `4g`.
        public var connectionEffectiveType: String? {
            get { dictionary.contextString(Key.connectionEffectiveType) }
            set { dictionary[Key.connectionEffectiveType.rawValue] = newValue }
        }

        /// Status of the hinge of a foldable device: `closed`, `partially_open` or `fully_open`.
        public var hingeStatus: String? {
            get { dictionary.contextString(Key.hingeStatus) }
            set { dictionary[Key.hingeStatus.rawValue] = newValue }
        }

        /// Whether the iOS app ran on a Mac.
        public var isiOSAppOnMac: Bool? {
            get { dictionary.contextBool(Key.isiOSAppOnMac) }
            set { dictionary[Key.isiOSAppOnMac.rawValue] = newValue }
        }

        /// Whether the app was built with Mac Catalyst.
        public var isMacCatalystApp: Bool? {
            get { dictionary.contextBool(Key.isMacCatalystApp) }
            set { dictionary[Key.isMacCatalystApp.rawValue] = newValue }
        }

        /// Whether the iOS app ran on visionOS.
        public var isiOSAppOnVisionOS: Bool? {
            get { dictionary.contextBool(Key.isiOSAppOnVisionOS) }
            set { dictionary[Key.isiOSAppOnVisionOS.rawValue] = newValue }
        }
    }
}
