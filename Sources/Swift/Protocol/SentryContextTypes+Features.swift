import Foundation

extension Contexts {
    /// Describes the feedback a user submitted.
    public struct Feedback: SentryContextEntry {

        enum Key: String {
            case message
            case name
            case contactEmail = "contact_email"
            case associatedEventId = "associated_event_id"
            case replayId = "replay_id"
            case source
        }

        /// The raw values, including keys without a typed property.
        public var dictionary: [String: Any]

        /// Creates the context from raw values.
        public init(_ dictionary: [String: Any] = [:]) {
            self.dictionary = dictionary
        }

        /// What the user wrote.
        public var message: String? {
            get { dictionary.contextString(Key.message) }
            set { dictionary[Key.message.rawValue] = newValue }
        }

        /// Name of the user.
        public var name: String? {
            get { dictionary.contextString(Key.name) }
            set { dictionary[Key.name.rawValue] = newValue }
        }

        /// Email address the user provided, which can differ from the email of the event's user.
        public var contactEmail: String? {
            get { dictionary.contextString(Key.contactEmail) }
            set { dictionary[Key.contactEmail.rawValue] = newValue }
        }

        /// Identifier of the event the feedback is about.
        public var associatedEventId: SentryId? {
            get { dictionary.contextSentryId(Key.associatedEventId) }
            set { dictionary[Key.associatedEventId.rawValue] = newValue?.sentryIdString }
        }

        /// Identifier of the session replay recorded with the feedback.
        public var replayId: SentryId? {
            get { dictionary.contextSentryId(Key.replayId) }
            set { dictionary[Key.replayId.rawValue] = newValue?.sentryIdString }
        }

        /// How the feedback was submitted, `widget` or `custom`.
        public var source: String? {
            get { dictionary.contextString(Key.source) }
            set { dictionary[Key.source.rawValue] = newValue }
        }
    }
}

extension Contexts {
    /// Describes the feature flags evaluated before an event.
    public struct Flags: SentryContextEntry {

        enum Key: String {
            case values
        }

        /// The raw values, including keys without a typed property.
        public var dictionary: [String: Any]

        /// Creates the context from raw values.
        public init(_ dictionary: [String: Any] = [:]) {
            self.dictionary = dictionary
        }

        /// Evaluated feature flags, in the order they were evaluated.
        public var values: [Evaluation]? {
            get { (dictionary[Key.values.rawValue] as? [[String: Any]])?.map(Evaluation.init) }
            set { dictionary[Key.values.rawValue] = newValue?.map(\.dictionary) }
        }

        /// Describes the evaluation of one feature flag.
        public struct Evaluation: SentryContextEntry {

            enum Key: String {
                case flag
                case result
            }

            /// The raw values, including keys without a typed property.
            public var dictionary: [String: Any]

            /// Creates the context from raw values.
            public init(_ dictionary: [String: Any] = [:]) {
                self.dictionary = dictionary
            }

            /// Name of the feature flag.
            public var flag: String? {
                get { dictionary.contextString(Key.flag) }
                set { dictionary[Key.flag.rawValue] = newValue }
            }

            /// Result of the evaluation. The SDK only sets booleans, but Sentry accepts any JSON value.
            public var result: Any? {
                get { dictionary[Key.result.rawValue] }
                set { dictionary[Key.result.rawValue] = newValue }
            }
        }
    }
}

extension Contexts {
    /// Describes the GraphQL operation of a failed request.
    struct GraphQL: SentryContextEntry {

        enum Key: String {
            case operationName = "operation_name"
        }

        /// The raw values, including keys without a typed property.
        var dictionary: [String: Any]

        /// Creates the context from raw values.
        init(_ dictionary: [String: Any] = [:]) {
            self.dictionary = dictionary
        }

        /// Name of the operation.
        var operationName: String? {
            get { dictionary.contextString(Key.operationName) }
            set { dictionary[Key.operationName.rawValue] = newValue }
        }
    }
}

extension Contexts {
    /// Describes the profile recorded during a transaction.
    public struct Profile: SentryContextEntry {

        enum Key: String {
            case profilerId = "profiler_id"
        }

        /// The raw values, including keys without a typed property.
        public var dictionary: [String: Any]

        /// Creates the context from raw values.
        public init(_ dictionary: [String: Any] = [:]) {
            self.dictionary = dictionary
        }

        /// Identifier of the profiler session.
        public var profilerId: SentryId? {
            get { dictionary.contextSentryId(Key.profilerId) }
            set { dictionary[Key.profilerId.rawValue] = newValue?.sentryIdString }
        }
    }
}

extension Contexts {
    /// Describes the session replay recorded during an event.
    public struct Replay: SentryContextEntry {

        enum Key: String {
            case replayId = "replay_id"
        }

        /// The raw values, including keys without a typed property.
        public var dictionary: [String: Any]

        /// Creates the context from raw values.
        public init(_ dictionary: [String: Any] = [:]) {
            self.dictionary = dictionary
        }

        /// Identifier of the session replay.
        public var replayId: SentryId? {
            get { dictionary.contextSentryId(Key.replayId) }
            set { dictionary[Key.replayId.rawValue] = newValue?.sentryIdString }
        }
    }
}

extension Contexts.Feedback {
    /// `false` when an ID is set that isn't a UUID, which `associatedEventId` reads as `nil`.
    ///
    /// Event processors and hybrid SDKs can write any raw value.
    var hasValidAssociatedEventId: Bool {
        guard let rawId = dictionary[Key.associatedEventId.rawValue] else {
            return true
        }
        return (rawId as? String).map(Self.isUUIDString) ?? false
    }

    /// Accepts both the dashed UUID format and the 32-character format Sentry uses for IDs.
    private static func isUUIDString(_ string: String) -> Bool {
        if UUID(uuidString: string) != nil {
            return true
        }

        let characters = Array(string.utf16)
        guard characters.count == 32 else {
            return false
        }

        var dashed = [unichar]()
        for (index, character) in characters.enumerated() {
            if index == 8 || index == 12 || index == 16 || index == 20 {
                dashed.append(unichar(UInt8(ascii: "-")))
            }
            dashed.append(character)
        }
        return UUID(uuidString: String(utf16CodeUnits: dashed, count: dashed.count)) != nil
    }
}
