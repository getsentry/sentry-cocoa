import Foundation

/// A Sentry identifier. A Sentry ID is a UUID stored as a 32-character hexadecimal string
/// without dashes.
@objc(SentryId)
public class SentryId: NSObject {
    private let identifier: UUID

    /// A `SentryId` with an empty UUID `00000000000000000000000000000000`.
    @objc public static var empty: SentryId {
        SentryId(uuidString: "00000000-0000-0000-0000-000000000000")
    }

    /// A 32 lowercase character hexadecimal string description of the `SentryId`, such as
    /// `12c2d058d58442709aa2eca08bf20986`.
    @objc public var sentryIdString: String {
        identifier.uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }

    /// The UUID this identifier was created from.
    @_spi(Private)
    @objc public var uuid: UUID {
        identifier
    }

    /// Creates a `SentryId` with a random UUID.
    @objc public override init() {
        identifier = UUID()
        super.init()
    }

    /// Creates a `SentryId` with the given UUID.
    @objc(initWithUuid:)
    public init(uuid: UUID) {
        identifier = uuid
        super.init()
    }

    /// Creates a `SentryId` from a 32 character hexadecimal string without dashes, such as
    /// `12c2d058d58442709aa2eca08bf20986`, or a 36 character hexadecimal string, such as
    /// `12c2d058-d584-4270-9aa2-eca08bf20986`.
    ///
    /// Invalid strings produce ``SentryId/empty``.
    @objc(initWithUUIDString:)
    public init(uuidString: String) {
        if let parsed = SentryId.parseUUIDString(uuidString) {
            identifier = parsed
        } else {
            identifier = UUID(uuidString: "00000000-0000-0000-0000-000000000000") ?? UUID()
        }
        super.init()
    }

    /// Parses a dashed or 32 character hexadecimal UUID string.
    ///
    /// Returns `nil` when the string is not a UUID. ``init(uuidString:)`` turns that `nil` into
    /// ``SentryId/empty``.
    @_spi(Private)
    @objc(sentry_parseUUIDString:)
    public class func parseUUIDString(_ uuidString: String) -> UUID? {
        if let parsed = UUID(uuidString: uuidString) {
            return parsed
        }
        guard uuidString.count == 32 else {
            return nil
        }

        var dashed = ""
        dashed.reserveCapacity(36)
        for (index, character) in uuidString.enumerated() {
            if index == 8 || index == 12 || index == 16 || index == 20 {
                dashed.append("-")
            }
            dashed.append(character)
        }
        return UUID(uuidString: dashed)
    }

    public override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? SentryId else {
            return false
        }
        return identifier == other.identifier
    }

    public override var hash: Int {
        (identifier as NSUUID).hash
    }

    public override var description: String {
        sentryIdString
    }
}

/// Bridges an `Any` value coming from Objective-C to `SentryId`.
func sentryId(from object: Any?) -> SentryId {
    guard let sentryId = object as? SentryId else {
        SentrySDKLog.error(
            "Expected a SentryId and received \(String(describing: object.map { type(of: $0) }))). Returning an empty id."
        )
        return SentryId.empty
    }
    return sentryId
}

/// Bridges an `Any` value coming from Objective-C to `SentryId`, keeping `nil` when Objective-C
/// passed `nil`.
func optionalSentryId(from object: Any?) -> SentryId? {
    if object == nil {
        return nil
    }
    guard let sentryId = object as? SentryId else {
        SentrySDKLog.error(
            "Expected a SentryId and received \(String(describing: type(of: object)))."
        )
        return nil
    }
    return sentryId
}
