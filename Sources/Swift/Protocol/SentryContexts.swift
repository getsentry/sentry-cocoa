internal import _SentryPrivate
import Foundation

/// Structured contexts sent with an ``Event``, such as the app, device and operating system.
///
/// Use the typed properties for contexts the SDK knows, and the subscript for custom contexts:
///
/// ```swift
/// options.beforeSend = { event, _ in
///     event.context?.app?.version = "1.2.3"
///     event.context?["checkout"] = ["step": "payment"]
///     return event
/// }
/// ```
///
/// The typed properties read and write the same data as ``dictionary``, so keys without a typed
/// property are kept. A typed property is `nil` when its value is missing or has another type.
public struct Contexts: ExpressibleByDictionaryLiteral {

    enum Name: String {
        case app
        case culture
        case device
        case feedback
        case flags
        case graphql
        case os
        case profile
        case replay
        case response
        case runtime
        case trace
        case userInfo = "user info"
    }

    /// All contexts by name.
    ///
    /// Entries are usually one dictionary per context. Crash reports also store other JSON values.
    public var dictionary: [String: Any]

    /// Creates contexts from a dictionary of context names and values.
    public init(_ dictionary: [String: Any] = [:]) {
        self.dictionary = dictionary
    }

    /// Creates contexts from a dictionary literal. The last value wins for duplicate names.
    public init(dictionaryLiteral elements: (String, Any)...) {
        dictionary = Dictionary(elements) { _, last in last }
    }

    /// Whether there are no contexts.
    public var isEmpty: Bool {
        dictionary.isEmpty
    }

    /// Reads or writes the raw value of the context called `name`. Assign `nil` to remove it.
    public subscript(name: String) -> Any? {
        get { dictionary[name] }
        set { dictionary[name] = newValue }
    }

    /// The app that sent the event.
    public var app: App? {
        get { entry(.app).map(App.init) }
        set { dictionary[Name.app.rawValue] = newValue?.dictionary }
    }

    /// The user's locale and calendar settings.
    public var culture: Culture? {
        get { entry(.culture).map(Culture.init) }
        set { dictionary[Name.culture.rawValue] = newValue?.dictionary }
    }

    /// The device that sent the event.
    public var device: Device? {
        get { entry(.device).map(Device.init) }
        set { dictionary[Name.device.rawValue] = newValue?.dictionary }
    }

    /// The feedback the user submitted.
    public var feedback: Feedback? {
        get { entry(.feedback).map(Feedback.init) }
        set { dictionary[Name.feedback.rawValue] = newValue?.dictionary }
    }

    /// The feature flags evaluated before the event.
    public var flags: Flags? {
        get { entry(.flags).map(Flags.init) }
        set { dictionary[Name.flags.rawValue] = newValue?.dictionary }
    }

    /// The GraphQL operation of a failed request.
    var graphql: GraphQL? {
        get { entry(.graphql).map(GraphQL.init) }
        set { dictionary[Name.graphql.rawValue] = newValue?.dictionary }
    }

    /// The operating system of the device.
    public var os: OS? {
        get { entry(.os).map(OS.init) }
        set { dictionary[Name.os.rawValue] = newValue?.dictionary }
    }

    /// The profile recorded during a ``Transaction``.
    ///
    /// The SDK sets this when it serializes the transaction, so it's missing in `beforeSend` and
    /// changes to it are overwritten.
    public var profile: Profile? {
        get { entry(.profile).map(Profile.init) }
        set { dictionary[Name.profile.rawValue] = newValue?.dictionary }
    }

    /// The session replay recorded during the event.
    public var replay: Replay? {
        get { entry(.replay).map(Replay.init) }
        set { dictionary[Name.replay.rawValue] = newValue?.dictionary }
    }

    /// The HTTP response that caused the event.
    public var response: Response? {
        get { entry(.response).map(Response.init) }
        set { dictionary[Name.response.rawValue] = newValue?.dictionary }
    }

    /// The runtime the app runs in, such as Mac Catalyst.
    public var runtime: Runtime? {
        get { entry(.runtime).map(Runtime.init) }
        set { dictionary[Name.runtime.rawValue] = newValue?.dictionary }
    }

    /// The trace and span the event belongs to.
    ///
    /// For a ``Transaction``, the SDK replaces this with the transaction's own trace when it
    /// serializes the event.
    public var trace: Trace? {
        get { entry(.trace).map(Trace.init) }
        set { dictionary[Name.trace.rawValue] = newValue?.dictionary }
    }

    /// The `userInfo` of the `NSError` or `NSException` that caused the event. Its keys are up to the app.
    var userInfo: [String: Any]? {
        get { entry(.userInfo) }
        set { dictionary[Name.userInfo.rawValue] = newValue }
    }

    /// Merges other contexts into these. Entries merge recursively, and `other` wins for equal keys.
    func merging(_ other: Contexts) -> Contexts {
        Contexts(Self.merge(dictionary, with: other.dictionary))
    }

    private static func merge(_ base: [String: Any], with other: [String: Any]) -> [String: Any] {
        base.merging(other) { baseValue, otherValue in
            // Casting from `AnyObject` instead of `Any` keeps the Swift runtime from looking up
            // an `Error` conformance for every type of value that is not a dictionary.
            guard let baseEntry = (baseValue as AnyObject) as? [String: Any],
                  let otherEntry = (otherValue as AnyObject) as? [String: Any] else {
                return otherValue
            }
            return merge(baseEntry, with: otherEntry)
        }
    }

    private func entry(_ name: Name) -> [String: Any]? {
        contextEntry(dictionary[name.rawValue])
    }
}

/// A typed context, such as ``Contexts/App``.
protocol SentryContextEntry {
    var dictionary: [String: Any] { get set }
    init(_ dictionary: [String: Any])
}

extension SentryContextEntry {
    var isEmpty: Bool {
        dictionary.isEmpty
    }
}

/// Reads one context entry as a dictionary.
///
/// ``Contexts`` stores arbitrary JSON values, so a subscript is `Any?`.
func contextEntry(_ value: Any?) -> [String: Any]? {
    value as? [String: Any]
}

extension SentryId {
    /// `nil` when the string isn't a valid ID, instead of an empty ID.
    convenience init?(validating string: String) {
        self.init(uuidString: string)
        if self == SentryId.empty { return nil }
    }
}

// Values come from Swift, Objective-C and decoded JSON, so numbers are read through `NSNumber`
// instead of casting to one Swift type. The setters store numbers as `NSNumber` for the same reason:
// a raw value can then be cast to any numeric type that fits it.
extension Dictionary where Key == String, Value == Any {
    func contextString<K: RawRepresentable<String>>(_ key: K) -> String? {
        self[key.rawValue] as? String
    }

    func contextBool<K: RawRepresentable<String>>(_ key: K) -> Bool? {
        (self[key.rawValue] as? NSNumber) as? Bool
    }

    func contextDouble<K: RawRepresentable<String>>(_ key: K) -> Double? {
        (self[key.rawValue] as? NSNumber)?.doubleValue
    }

    /// `nil` when the number has a fraction or doesn't fit, instead of a wrong value.
    func contextInteger<T: FixedWidthInteger, K: RawRepresentable<String>>(_ key: K) -> T? {
        guard let number = self[key.rawValue] as? NSNumber else { return nil }
        // Compare as text, since a `Double` can't represent every 64-bit integer.
        return T(number.stringValue)
    }

    func contextSentryId<K: RawRepresentable<String>>(_ key: K) -> SentryId? {
        contextString(key).flatMap(SentryId.init(validating:))
    }

    func contextSpanId<K: RawRepresentable<String>>(_ key: K) -> SpanId? {
        guard let value = contextString(key) else { return nil }
        let id = SpanId(value: value)
        return id == SpanId.empty ? nil : id
    }
}
