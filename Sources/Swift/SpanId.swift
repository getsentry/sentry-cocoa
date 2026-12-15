import Foundation

/// A 16 character id.
@objc(SentrySpanId)
public class SpanId: NSObject, NSCopying {
    private static let emptyValue = "0000000000000000"
    private static let sharedEmpty = SpanId(value: emptyValue)

    private let value: String

    /// Creates a span id with a random 16 character id.
    @objc
    public convenience override init() {
        self.init(uuid: UUID())
    }

    /// Creates a span id from the first 16 hexadecimal digits of the UUID, after dashes are removed.
    @objc(initWithUUID:)
    public convenience init(uuid: UUID) {
        let hex = uuid.uuidString.lowercased().replacingOccurrences(of: "-", with: "")
        self.init(value: String(hex.prefix(16)))
    }

    /// Creates a span id from a 16 character string.
    ///
    /// A string of any other length produces an empty span id.
    @objc(initWithValue:)
    public init(value: String) {
        if value.count == 16 {
            self.value = value.lowercased()
        } else {
            self.value = SpanId.emptyValue
        }
        super.init()
    }

    /// The span id value.
    @objc public var sentrySpanIdString: String {
        value
    }

    /// A span id with an empty id `0000000000000000`.
    @objc public static var empty: SpanId {
        sharedEmpty
    }

    public override var description: String {
        value
    }

    public override func isEqual(_ object: Any?) -> Bool {
        if object as AnyObject === self {
            return true
        }
        guard let other = object as? SpanId, type(of: self) == type(of: other) else {
            return false
        }
        return value == other.value
    }

    public override var hash: Int {
        (value as NSString).hash
    }

    /// Returns a copy with the same span id string.
    public func copy(with zone: NSZone? = nil) -> Any {
        SpanId(value: value)
    }
}
