#if hasFeature(CheckImplementationOnly)
@_implementationOnly import _SentryPrivate
#else
internal import _SentryPrivate
#endif
import Foundation

/// Information describing the user associated with an event.
///
/// The Objective-C name is `SentryUser`. This class is not open, so code outside the SDK
/// cannot subclass it or override its members. Swift callers read ``hash`` instead of calling
/// `hash()`.
@objc(SentryUser)
public class User: NSObject, NSCopying {

    /// State is modelled as a single struct that's guarded by this lock.
    private let state = SentryMutex(SentryUserState())

    /// Optional identifier of the user.
    @objc public var userId: String? {
        get { state.withLock { $0.userId } }
        set { state.withLock { $0.userId = newValue } }
    }

    /// Optional email of the user.
    @objc public var email: String? {
        get { state.withLock { $0.email } }
        set { state.withLock { $0.email = newValue } }
    }

    /// Optional username.
    @objc public var username: String? {
        get { state.withLock { $0.username } }
        set { state.withLock { $0.username = newValue } }
    }

    /// Optional IP address.
    @objc public var ipAddress: String? {
        get { state.withLock { $0.ipAddress } }
        set { state.withLock { $0.ipAddress = newValue } }
    }

    /// Optional human-readable name.
    @objc public var name: String? {
        get { state.withLock { $0.name } }
        set { state.withLock { $0.name = newValue } }
    }

    /// Optional geographical location of the user.
    ///
    /// `geo` stays the Objective-C `SentryGeo` type until that type is converted.
    @objc public var geo: Geo? {
        get { state.withLock { $0.geo } }
        set { state.withLock { $0.geo = newValue } }
    }

    /// Optional additional data.
    @objc public var data: [String: Any]? {
        get { state.withLock { $0.data } }
        set { state.withLock { $0.data = newValue } }
    }

    /// Fields from a dictionary payload that are not modeled properties.
    ///
    /// Kept available to Key-Value Coding because existing callers and tests round-trip it that way.
    /// It is not public API.
    @objc var unknown: [String: Any]? {
        get { state.withLock { $0.unknown } }
        set { state.withLock { $0.unknown = newValue } }
    }

    /// Creates an empty user.
    public override init() {
        super.init()
    }

    /// Creates a user with the given identifier.
    @objc(initWithUserId:)
    public init(userId: String) {
        super.init()
        state.withLock { $0.userId = userId }
    }

    /// Creates a user from a dictionary payload.
    ///
    /// No Objective-C file calls this initializer, so it stays a Swift initializer. `name` remains a
    /// normal property and is not parsed here; a `name` entry stays in ``unknown``, matching the
    /// previous parser.
    convenience init(dictionary: [String: Any]) {
        self.init()
        let parsed = Self.parsed(dictionary)
        state.withLock { $0 = parsed }
    }

    public override func isEqual(_ object: Any?) -> Bool {
        guard let user = object as? User else { return false }
        return isEqual(to: user)
    }

    /// Compares every user field, including dictionary-only fields.
    @discardableResult
    @objc(isEqualToUser:)
    public func isEqual(to user: User?) -> Bool {
        // Objective-C callers can pass nil, which the previous implementation reported as unequal.
        guard let user else { return false }
        if user === self {
            return true
        }
        return snapshot().isEqual(to: user.snapshot())
    }

    public override var hash: Int {
        snapshot().hashValue
    }

    /// Returns a user whose fields are independent of later changes to this user.
    ///
    /// The copy is always a `User`, including when the receiver is a subclass.
    public func copy(with zone: NSZone? = nil) -> Any {
        let clone = User()
        clone.state.withLock { $0 = snapshot().copied(with: zone) }
        return clone
    }

    /// Serializes the user into the Sentry payload dictionary.
    ///
    /// `@_spi(Private)` keeps `serialize()` out of the published API dump. It stays `@objc` so the Objective-C category in `SentryClient.m` can call it.
    @_spi(Private)
    @discardableResult
    @objc
    public func serialize() -> [String: Any] {
        snapshot().serialized()
    }

    private func snapshot() -> SentryUserState {
        state.withLock { $0 }
    }

    private static func parsed(_ dictionary: [String: Any]) -> SentryUserState {
        let source = dictionary as NSDictionary
        var parsed = SentryUserState()
        var unknown: [String: Any] = [:]
        for case let key as String in source.allKeys {
            guard let value = source.value(forKey: key) else { continue }
            if !parsed.assignKnownField(key: key, value: value) {
                unknown[key] = value
            }
        }
        if !unknown.isEmpty {
            parsed.unknown = unknown
        }
        return parsed
    }
}

private struct SentryUserState: Equatable, Hashable {
    var userId: String?
    var email: String?
    var username: String?
    var ipAddress: String?
    var name: String?
    var geo: Geo?
    var data: [String: Any]?
    var unknown: [String: Any]?

    mutating func assignKnownField(key: String, value: Any) -> Bool {
        let isString = value is NSString
        let isDictionary = value is NSDictionary
        switch key {
        case "id" where isString:
            userId = value as? String
        case "email" where isString:
            email = value as? String
        case "username" where isString:
            username = value as? String
        case "ip_address" where isString:
            ipAddress = value as? String
        case "data" where isDictionary:
            guard let data = value as? [String: Any] else { return false }
            self.data = data
        case "geo" where isDictionary:
            guard let geo = value as? [String: Any] else { return false }
            self.geo = Geo(dictionary: geo)
        default:
            return false
        }
        return true
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.isEqual(to: rhs)
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(userId)
        hasher.combine(email)
        hasher.combine(username)
        hasher.combine(ipAddress)
        hasher.combine(name)
        hasher.combine(geo?.hash)
        hasher.combine((data as NSDictionary?)?.hash)
        hasher.combine((unknown as NSDictionary?)?.hash)
    }

    func isEqual(to other: Self) -> Bool {
        userId == other.userId
            && email == other.email
            && username == other.username
            && ipAddress == other.ipAddress
            && name == other.name
            && equalGeo(geo, other.geo)
            && equalDictionaries(data, other.data)
            && equalDictionaries(unknown, other.unknown)
    }

    func copied(with zone: NSZone?) -> Self {
        var copy = self
        copy.geo = geo?.copy(with: zone) as? Geo
        copy.data = data?.copiedUserDictionary()
        copy.unknown = unknown?.copiedUserDictionary()
        return copy
    }

    func serialized() -> [String: Any] {
        var serialized: [String: Any] = [:]
        set("id", userId, on: &serialized)
        set("email", email, on: &serialized)
        set("username", username, on: &serialized)
        set("ip_address", ipAddress, on: &serialized)
        set("name", name, on: &serialized)
        if let geo {
            serialized["geo"] = geo.serialize()
        }
        if let data, let sanitized = sentry_sanitize_dictionary(data as NSDictionary) {
            serialized["data"] = sanitized
        }
        if let unknown {
            for (key, value) in unknown {
                serialized[key] = value
            }
        }
        return serialized
    }
}

extension Dictionary where Key == String, Value == Any {
    fileprivate func copiedUserDictionary() -> [String: Any] {
        (self as NSDictionary).copy() as? [String: Any] ?? self
    }
}

private func equalGeo(_ lhs: Geo?, _ rhs: Geo?) -> Bool {
    if lhs === rhs {
        return true
    }
    guard let lhs, let rhs else {
        return false
    }
    return lhs.isEqual(to: rhs)
}

private func equalDictionaries(_ lhs: [String: Any]?, _ rhs: [String: Any]?) -> Bool {
    let left = lhs as NSDictionary?
    let right = rhs as NSDictionary?
    if left === right {
        return true
    }
    guard let left, let right else {
        return false
    }
    return left.isEqual(right)
}

private func set(_ key: String, _ value: String?, on data: inout [String: Any]) {
    if let value {
        data[key] = value
    }
}
