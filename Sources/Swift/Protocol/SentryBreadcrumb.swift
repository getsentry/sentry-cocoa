internal import _SentryPrivate
import Foundation

// SwiftPM's header module does not import the SentryDefines.h block typedef that names
// Breadcrumb. The alias is unconditional so the Xcode and SwiftPM API dumps publish the same name.
/// Mutates a breadcrumb before the SDK stores it. Return `nil` to drop the breadcrumb.
public typealias SentryBeforeBreadcrumbCallback = (Breadcrumb) -> Breadcrumb?

/// A breadcrumb recorded alongside an event.
@objc(SentryBreadcrumb)
@objcMembers
public class Breadcrumb: NSObject {
    private struct State {
        var level: SentryLevel
        var category: String
        var timestamp: Date?
        var type: String?
        var message: String?
        var origin: String?
        var data: [String: Any]?
    }

    // One lock covers every field. SentryMutex does not re-enter, so operations that need a
    // consistent value capture `State` once instead of calling another locked member.
    private var state: SentryMutex<State>

    /// The severity of the breadcrumb.
    public var level: SentryLevel {
        get { state.withLock { $0.level } }
        set { state.withLock { $0.level = newValue } }
    }

    /// The category used to group related breadcrumbs.
    public var category: String {
        get { state.withLock { $0.category } }
        set { state.withLock { $0.category = newValue } }
    }

    /// The time at which the breadcrumb was recorded.
    public var timestamp: Date? {
        get { state.withLock { $0.timestamp } }
        set { state.withLock { $0.timestamp = newValue } }
    }

    /// The kind of breadcrumb, such as `http`, `user`, or `navigation`.
    public var type: String? {
        get { state.withLock { $0.type } }
        set { state.withLock { $0.type = newValue } }
    }

    /// The human-readable breadcrumb message.
    public var message: String? {
        get { state.withLock { $0.message } }
        set { state.withLock { $0.message = newValue } }
    }

    /// The source that produced the breadcrumb, such as a hybrid SDK runtime.
    public var origin: String? {
        get { state.withLock { $0.origin } }
        set { state.withLock { $0.origin = newValue } }
    }

    /// Additional data attached to the breadcrumb.
    ///
    /// The returned dictionary is a top-level copy. Change it with ``setData(value:key:)``.
    public var data: [String: Any]? {
        state.withLock { $0.data }
    }

    /// Stores one entry in ``data``.
    ///
    /// Pass `nil` to remove `key`. Removing a key before any data exists does not allocate storage.
    /// - Parameters:
    ///   - value: The value to store, or `nil` to remove the key.
    ///   - key: The key to update.
    @objc(setDataValue:forKey:)
    public func setData(value: Any?, key: String) {
        state.withLock { state in
            if state.data == nil {
                guard value != nil else { return }
                state.data = [:]
            }
            if let value {
                state.data?[key] = value
            } else {
                state.data?.removeValue(forKey: key)
            }
        }
    }

    /// Creates a breadcrumb at `info` level in the `default` category.
    public override init() {
        state = SentryMutex(State(level: .info, category: "default", timestamp: Date()))
        super.init()
    }

    /// Creates a breadcrumb and records the current time.
    /// - Parameters:
    ///   - level: The severity of the breadcrumb.
    ///   - category: The category used to group the breadcrumb.
    @objc(initWithLevel:category:)
    public init(level: SentryLevel, category: String) {
        state = SentryMutex(State(level: level, category: category, timestamp: Date()))
        super.init()
    }

    /// Creates a breadcrumb with an independent copy of `data`.
    /// - Parameters:
    ///   - level: The severity of the breadcrumb.
    ///   - category: The category used to group the breadcrumb.
    ///   - data: Additional data. An empty dictionary is retained and does not become `nil`.
    @_spi(Private)
    @objc(initWithLevel:category:data:)
    public convenience init(level: SentryLevel, category: String, data: [String: Any]) {
        self.init(level: level, category: category)
        state.withLock { $0.data = data }
    }

    /// Creates a breadcrumb from a serialized dictionary.
    ///
    /// A missing or non-string category becomes `default`. Other absent fields stay empty, including
    /// the level and timestamp.
    /// - Parameter dictionary: The serialized breadcrumb fields.
    @_spi(Private)
    @objc(initWithDictionary:)
    public init(dictionary: [String: Any]) {
        state = SentryMutex(Self.state(from: dictionary))
        super.init()
    }

    /// Returns a breadcrumb whose stored fields no longer change with the receiver.
    @_spi(Private)
    @objc
    public func snapshotCopy() -> Breadcrumb {
        let copy = Breadcrumb()
        let snapshot = state.withLock { $0 }
        copy.state = SentryMutex(snapshot)
        return copy
    }

    /// Serializes the breadcrumb into the Sentry payload dictionary.
    @_spi(Private)
    @objc
    public func serialize() -> [String: Any] {
        serializedDictionary() as? [String: Any] ?? [:]
    }

    /// Compares the receiver with another object.
    /// - Parameter object: The object to compare.
    /// - Returns: `true` when `object` is a breadcrumb with the same fields.
    public override func isEqual(_ object: Any?) -> Bool {
        guard let breadcrumb = object as? Breadcrumb else { return false }
        return isEqual(to: breadcrumb)
    }

    /// Compares two breadcrumbs by their recorded fields.
    /// - Parameter breadcrumb: The breadcrumb to compare.
    /// - Returns: `true` when every recorded field is equal.
    @objc(isEqualToBreadcrumb:)
    public func isEqual(to breadcrumb: Breadcrumb) -> Bool {
        if breadcrumb === self {
            return true
        }
        // Capture each side separately. Taking both locks together can deadlock.
        let lhs = state.withLock { $0 }
        let rhs = breadcrumb.state.withLock { $0 }
        return Self.sameFields(lhs, rhs)
    }

    /// The breadcrumb's hash.
    ///
    /// Swift exposes the inherited ``NSObject/hash`` property. Objective-C `-hash` still uses the
    /// same fields and the previous Foundation hash values.
    public override var hash: Int {
        Self.legacyHash(of: state.withLock { $0 })
    }

    /// A description containing the Objective-C class name and serialized fields.
    public override var description: String {
        String(format: "<%@: %p, %@>", NSStringFromClass(Self.self), self, serializedDictionary())
    }

    private func serializedDictionary() -> NSDictionary {
        let snapshot = state.withLock { $0 }
        let serializedData = NSMutableDictionary()
        serializedData.setValue(SentryLevelHelper.nameForLevel(snapshot.level), forKey: "level")
        if let timestamp = snapshot.timestamp {
            serializedData.setValue(sentry_toIso8601String(timestamp), forKey: "timestamp")
        }
        serializedData.setValue(snapshot.category, forKey: "category")
        serializedData.setValue(snapshot.type, forKey: "type")
        serializedData.setValue(snapshot.origin, forKey: "origin")
        serializedData.setValue(snapshot.message, forKey: "message")
        if let data = snapshot.data, !data.isEmpty {
            serializedData.setValue(sentry_sanitize_dictionary(data as NSDictionary), forKey: "data")
        }
        return serializedData
    }
}

private func sameString(_ lhs: String?, _ rhs: String?) -> Bool {
    switch (lhs, rhs) {
    case (nil, nil):
        return true
    case let (lhs?, rhs?):
        return (lhs as NSString).isEqual(to: rhs)
    default:
        return false
    }
}

private func sameDate(_ lhs: Date?, _ rhs: Date?) -> Bool {
    switch (lhs, rhs) {
    case (nil, nil):
        return true
    case let (lhs?, rhs?):
        return (lhs as NSDate).isEqual(to: rhs as Date)
    default:
        return false
    }
}

private func sameData(_ lhs: [String: Any]?, _ rhs: [String: Any]?) -> Bool {
    switch (lhs, rhs) {
    case (nil, nil):
        return true
    case let (lhs?, rhs?):
        return (lhs as NSDictionary).isEqual(to: rhs)
    default:
        return false
    }
}

private extension Breadcrumb {
    private static func sameFields(_ lhs: State, _ rhs: State) -> Bool {
        lhs.level == rhs.level
            && sameString(lhs.category, rhs.category)
            && sameDate(lhs.timestamp, rhs.timestamp)
            && sameString(lhs.type, rhs.type)
            && sameString(lhs.origin, rhs.origin)
            && sameString(lhs.message, rhs.message)
            && sameData(lhs.data, rhs.data)
    }

    private static func legacyHash(of state: State) -> Int {
        var hash = 17
        hash = hash &* 23 &+ Int(state.level.rawValue)
        hash = hash &* 23 &+ (state.category as NSString).hash
        hash = hash &* 23 &+ ((state.timestamp as NSDate?)?.hash ?? 0)
        hash = hash &* 23 &+ ((state.type as NSString?)?.hash ?? 0)
        hash = hash &* 23 &+ ((state.origin as NSString?)?.hash ?? 0)
        hash = hash &* 23 &+ ((state.message as NSString?)?.hash ?? 0)
        hash = hash &* 23 &+ ((state.data as NSDictionary?)?.hash ?? 0)
        return hash
    }

    private static func state(from dictionary: [String: Any]) -> State {
        var parsed = State(level: .none, category: "default", timestamp: nil)
        if let levelName = dictionary["level"] as? String {
            parsed.level = SentryLevelHelper.levelForName(levelName)
        }
        if let timestamp = dictionary["timestamp"] as? String {
            parsed.timestamp = sentry_fromIso8601String(timestamp)
        }
        if let category = dictionary["category"] as? String {
            parsed.category = category
        }
        if let type = dictionary["type"] as? String {
            parsed.type = type
        }
        if let origin = dictionary["origin"] as? String {
            parsed.origin = origin
        }
        if let message = dictionary["message"] as? String {
            parsed.message = message
        }
        if let data = dictionary["data"] as? [String: Any] {
            parsed.data = data
        }
        return parsed
    }
}
