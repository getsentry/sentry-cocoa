internal import _SentryPrivate
import Foundation

/// How an error was generated and handled.
@objc(SentryMechanism)
@objcMembers
public class Mechanism: NSObject, Decodable {

    private enum CodingKeys: String, CodingKey {
        case type
        case handled
        case synthetic
        case desc = "description"
        case data
        case helpLink = "help_link"
        case meta
    }

    /// A unique identifier of this mechanism determining rendering and processing
    /// of the mechanism data.
    public var type: String

    /// Human readable description of the error mechanism and a possible hint on
    /// how to solve this error.
    ///
    /// `desc` stays the name because `description` overlaps `NSObject.description`.
    public var desc: String?

    /// Arbitrary extra data that might help the user understand the error thrown
    /// by this mechanism.
    public var data: [String: Any]?

    /// Flag indicating whether the exception has been handled by the user
    /// (for example via try/catch).
    @NSCopying public var handled: NSNumber?

    /// An optional flag indicating a synthetic exception.
    ///
    /// See https://develop.sentry.dev/sdk/event-payloads/exception/#exception-mechanism.
    @NSCopying public var synthetic: NSNumber?

    /// Fully qualified URL to an online help resource, possibly interpolated
    /// with error parameters.
    public var helpLink: String?

    /// Information from the operating system or runtime on the exception
    /// mechanism.
    ///
    /// `meta` stays the Objective-C `SentryMechanismContext` type until that type
    /// is converted.
    public var meta: MechanismContext?

    // Do not declare `init()`. Leaving it undeclared makes the generated header
    // mark both `-init` and `+new` unavailable. A `required` declaration leaves
    // `NSObject`'s `+new` callable.
    /// Creates a mechanism with its type.
    ///
    /// - Parameter type: Identifier that determines how the mechanism is rendered.
    @objc(initWithType:)
    public init(type: String) {
        self.type = type
        super.init()
    }

    /// Creates a mechanism by decoding its type and optional fields.
    public required convenience init(from decoder: any Decoder) throws {
        try self.init(decodedFrom: decoder)
    }

    private convenience init(decodedFrom decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        let type = try container.decode(String.self, forKey: .type)
        self.init(type: type)

        self.desc = try container.decodeIfPresent(String.self, forKey: .desc)
        self.data = decodeArbitraryData {
            try container.decodeIfPresent([String: ArbitraryData].self, forKey: .data)
        }
        self.handled = try container.decodeIfPresent(NSNumberDecodableWrapper.self, forKey: .handled)?.value
        self.synthetic = try container.decodeIfPresent(NSNumberDecodableWrapper.self, forKey: .synthetic)?.value
        self.helpLink = try container.decodeIfPresent(String.self, forKey: .helpLink)
        self.meta = try container.decodeIfPresent(MechanismContextDecodable.self, forKey: .meta)
    }

    /// Serializes the mechanism into the Sentry payload dictionary.
    ///
    /// SPI keeps this out of the public snapshot. The method stays in the
    /// generated header so the Objective-C serializable category can see it.
    @_spi(Private) @objc public func serialize() -> [String: Any] {
        var serializedData: [String: Any] = ["type": type]
        // `handled` is written as a JSON boolean. `synthetic` keeps the NSNumber.
        if let handled {
            serializedData["handled"] = NSNumber(value: handled.boolValue)
        }
        if let synthetic {
            serializedData["synthetic"] = synthetic
        }
        if let desc {
            serializedData["description"] = desc
        }
        if let sanitized = sentry_sanitize_dictionary(data as NSDictionary?) {
            serializedData["data"] = sanitized
        }
        if let helpLink {
            serializedData["help_link"] = helpLink
        }
        if let meta {
            serializedData["meta"] = meta.serialize()
        }
        return serializedData
    }
}
