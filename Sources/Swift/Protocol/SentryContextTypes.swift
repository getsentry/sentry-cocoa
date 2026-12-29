import Foundation

extension Contexts {
    /// Describes the app that sent an event.
    public struct App: SentryContextEntry {

        enum Key: String {
            case identifier = "app_identifier"
            case name = "app_name"
            case version = "app_version"
            case build = "app_build"
            case id = "app_id"
            case buildType = "build_type"
            case startTime = "app_start_time"
            case startType = "start_type"
            case memory = "app_memory"
            case isInForeground = "in_foreground"
            case isActive = "is_active"
            case viewNames = "view_names"
        }

        /// The raw values, including keys without a typed property.
        public var dictionary: [String: Any]

        /// Creates the context from raw values.
        public init(_ dictionary: [String: Any] = [:]) {
            self.dictionary = dictionary
        }

        /// Bundle identifier.
        public var identifier: String? {
            get { dictionary.contextString(Key.identifier) }
            set { dictionary[Key.identifier.rawValue] = newValue }
        }

        /// Name of the app.
        public var name: String? {
            get { dictionary.contextString(Key.name) }
            set { dictionary[Key.name.rawValue] = newValue }
        }

        /// Version shown to users, such as `1.2.3`.
        public var version: String? {
            get { dictionary.contextString(Key.version) }
            set { dictionary[Key.version.rawValue] = newValue }
        }

        /// Build number.
        public var build: String? {
            get { dictionary.contextString(Key.build) }
            set { dictionary[Key.build.rawValue] = newValue }
        }

        /// Identifier of the app binary.
        public var id: String? {
            get { dictionary.contextString(Key.id) }
            set { dictionary[Key.id.rawValue] = newValue }
        }

        /// How the app was built or distributed, such as `debug` or `app store`.
        public var buildType: String? {
            get { dictionary.contextString(Key.buildType) }
            set { dictionary[Key.buildType.rawValue] = newValue }
        }

        /// When the app started, as an ISO 8601 date.
        public var startTime: String? {
            get { dictionary.contextString(Key.startTime) }
            set { dictionary[Key.startTime.rawValue] = newValue }
        }

        /// Type of the app start, such as `cold` or `warm`.
        public var startType: String? {
            get { dictionary.contextString(Key.startType) }
            set { dictionary[Key.startType.rawValue] = newValue }
        }

        /// Memory used by the app, in bytes.
        public var memory: UInt64? {
            get { dictionary.contextInteger(Key.memory) }
            set { dictionary[Key.memory.rawValue] = newValue.map { NSNumber(value: $0) } }
        }

        /// Whether the app was in the foreground.
        public var isInForeground: Bool? {
            get { dictionary.contextBool(Key.isInForeground) }
            set { dictionary[Key.isInForeground.rawValue] = newValue }
        }

        /// Whether the app was active and receiving events.
        public var isActive: Bool? {
            get { dictionary.contextBool(Key.isActive) }
            set { dictionary[Key.isActive.rawValue] = newValue }
        }

        /// Names of the visible views.
        public var viewNames: [String]? {
            get { dictionary[Key.viewNames.rawValue] as? [String] }
            set { dictionary[Key.viewNames.rawValue] = newValue }
        }
    }
}

extension Contexts {
    /// Describes the locale and calendar settings of the user.
    public struct Culture: SentryContextEntry {

        enum Key: String {
            case calendar
            case displayName = "display_name"
            case locale
            case is24HourFormat = "is_24_hour_format"
            case timezone
        }

        /// The raw values, including keys without a typed property.
        public var dictionary: [String: Any]

        /// Creates the context from raw values.
        public init(_ dictionary: [String: Any] = [:]) {
            self.dictionary = dictionary
        }

        /// Localized name of the calendar.
        public var calendar: String? {
            get { dictionary.contextString(Key.calendar) }
            set { dictionary[Key.calendar.rawValue] = newValue }
        }

        /// Localized name of the locale.
        public var displayName: String? {
            get { dictionary.contextString(Key.displayName) }
            set { dictionary[Key.displayName.rawValue] = newValue }
        }

        /// Locale identifier, such as `en_US`.
        public var locale: String? {
            get { dictionary.contextString(Key.locale) }
            set { dictionary[Key.locale.rawValue] = newValue }
        }

        /// Whether times use the 24-hour format.
        public var is24HourFormat: Bool? {
            get { dictionary.contextBool(Key.is24HourFormat) }
            set { dictionary[Key.is24HourFormat.rawValue] = newValue }
        }

        /// Time zone identifier, such as `Europe/Vienna`.
        public var timezone: String? {
            get { dictionary.contextString(Key.timezone) }
            set { dictionary[Key.timezone.rawValue] = newValue }
        }
    }
}

extension Contexts {
    /// Describes the operating system of a device.
    public struct OS: SentryContextEntry {

        enum Key: String {
            case name
            case version
            case build
            case kernelVersion = "kernel_version"
            case isRooted = "rooted"
        }

        /// The raw values, including keys without a typed property.
        public var dictionary: [String: Any]

        /// Creates the context from raw values.
        public init(_ dictionary: [String: Any] = [:]) {
            self.dictionary = dictionary
        }

        /// Name of the operating system, such as `iOS`.
        public var name: String? {
            get { dictionary.contextString(Key.name) }
            set { dictionary[Key.name.rawValue] = newValue }
        }

        /// Version of the operating system.
        public var version: String? {
            get { dictionary.contextString(Key.version) }
            set { dictionary[Key.version.rawValue] = newValue }
        }

        /// Build of the operating system.
        public var build: String? {
            get { dictionary.contextString(Key.build) }
            set { dictionary[Key.build.rawValue] = newValue }
        }

        /// Full version string of the kernel.
        public var kernelVersion: String? {
            get { dictionary.contextString(Key.kernelVersion) }
            set { dictionary[Key.kernelVersion.rawValue] = newValue }
        }

        /// Whether the device is jailbroken.
        public var isRooted: Bool? {
            get { dictionary.contextBool(Key.isRooted) }
            set { dictionary[Key.isRooted.rawValue] = newValue }
        }
    }
}

extension Contexts {
    /// Describes the runtime an app runs in.
    public struct Runtime: SentryContextEntry {

        enum Key: String {
            case name
            case version
            case rawDescription = "raw_description"
        }

        /// The raw values, including keys without a typed property.
        public var dictionary: [String: Any]

        /// Creates the context from raw values.
        public init(_ dictionary: [String: Any] = [:]) {
            self.dictionary = dictionary
        }

        /// Name of the runtime, such as `Mac Catalyst App`.
        public var name: String? {
            get { dictionary.contextString(Key.name) }
            set { dictionary[Key.name.rawValue] = newValue }
        }

        /// Version of the runtime.
        public var version: String? {
            get { dictionary.contextString(Key.version) }
            set { dictionary[Key.version.rawValue] = newValue }
        }

        /// Unprocessed description of the runtime.
        public var rawDescription: String? {
            get { dictionary.contextString(Key.rawDescription) }
            set { dictionary[Key.rawDescription.rawValue] = newValue }
        }
    }
}
