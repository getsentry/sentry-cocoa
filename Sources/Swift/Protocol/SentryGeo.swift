import Foundation

/// Approximate geographical location of the end user or device.
///
/// Example of serialized data:
/// {
///   "geo": {
///     "country_code": "US",
///     "city": "Ashburn",
///     "region": "San Francisco"
///   }
/// }
///
public class Geo: Hashable {

    /// State is modelled as a single struct that's guarded by this lock.
    private let state = SentryMutex(SentryGeoState())

    /// Human readable city name.
    public var city: String? {
        get { state.withLock { $0.city } }
        set { state.withLock { $0.city = newValue } }
    }

    /// Two-letter country code (ISO 3166-1 alpha-2).
    public var countryCode: String? {
        get { state.withLock { $0.countryCode } }
        set { state.withLock { $0.countryCode = newValue } }
    }

    /// Human readable region name or code.
    public var region: String? {
        get { state.withLock { $0.region } }
        set { state.withLock { $0.region = newValue } }
    }

    /// Creates an empty geographical location.
    public init() {}

    /// Creates a geographical location from a dictionary payload.
    convenience init?(dictionary: [String: Any]) {
        self.init()
        let parsed = Self.parsed(dictionary)
        state.withLock { $0 = parsed }
    }

    /// Compares city, country code, and region.
    public static func == (lhs: Geo, rhs: Geo) -> Bool {
        lhs.isEqual(to: rhs)
    }

    /// Compares city, country code, and region.
    @discardableResult
    public func isEqual(to geo: Geo) -> Bool {
        if geo === self {
            return true
        }
        return snapshot().isEqual(to: geo.snapshot())
    }

    /// Hashes city, country code, and region.
    public func hash(into hasher: inout Hasher) {
        hasher.combine(snapshot())
    }

    /// Returns a geographical location whose fields are independent of later changes to this one.
    func copy() -> Geo {
        let clone = Geo()
        let copied = snapshot()
        clone.state.withLock { $0 = copied }
        return clone
    }

    /// Serializes the geographical location into the Sentry payload dictionary.
    @_spi(Private)
    @discardableResult
    public func serialize() -> [String: Any] {
        snapshot().serialized()
    }

    private func snapshot() -> SentryGeoState {
        state.withLock { $0 }
    }

    private static func parsed(_ dictionary: [String: Any]) -> SentryGeoState {
        let source = dictionary as NSDictionary
        var parsed = SentryGeoState()
        if let city = source["city"], city is NSString {
            parsed.city = city as? String
        }
        if let countryCode = source["country_code"], countryCode is NSString {
            parsed.countryCode = countryCode as? String
        }
        if let region = source["region"], region is NSString {
            parsed.region = region as? String
        }
        return parsed
    }
}

private extension Geo {
    struct SentryGeoState: Equatable, Hashable {
        var city: String?
        var countryCode: String?
        var region: String?

        func isEqual(to other: Self) -> Bool {
            city == other.city && countryCode == other.countryCode && region == other.region
        }

        func serialized() -> [String: Any] {
            var serialized: [String: Any] = [:]
            if let city {
                serialized["city"] = city
            }
            if let countryCode {
                serialized["country_code"] = countryCode
            }
            if let region {
                serialized["region"] = region
            }
            return serialized
        }
    }
}
