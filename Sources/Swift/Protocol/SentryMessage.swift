import Foundation

/// Carries a log message that describes an event or error. Optionally, it can carry a format
/// string and structured parameters. This can help to group similar messages into the same issue.
///
/// See [the message payload documentation](https://develop.sentry.dev/sdk/event-payloads/message/).
@objc(SentryMessage)
public class SentryMessage: NSObject, Decodable {

    private enum CodingKeys: String, CodingKey {
        case formatted
        case message
        case params
    }

    /// The fully formatted message. If missing, Sentry will try to interpolate the message. It
    /// must not exceed 8192 characters. Longer messages will be truncated.
    @objc public private(set) var formatted: String

    /// The raw message string (uninterpolated). It must not exceed 8192 characters. Longer
    /// messages will be truncated.
    @objc public var message: String?

    /// A list of formatting parameters for the raw message.
    @objc public var params: [String]?

    @available(*, unavailable)
    private override init() {
        fatalError("init() is unavailable")
    }

    /// Returns a message with its formatted value set.
    ///
    /// - Parameter formatted: The fully formatted message. If missing, Sentry will try to
    ///   interpolate the message. The backend will truncate messages longer than 8192 characters.
    @objc public init(formatted: String) {
        self.formatted = formatted
        super.init()
    }

    /// Creates a message by decoding its formatted value, raw message, and parameters.
    public required init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        formatted = try container.decode(String.self, forKey: .formatted)
        message = try container.decodeIfPresent(String.self, forKey: .message)
        params = try container.decodeIfPresent([String].self, forKey: .params)

        super.init()
    }

    // Keep the Objective-C dictionary format even when SentryClient.o isn't linked.
    @_spi(Private) public override var description: String {
        String(format: "<%@: %p, %@>", NSStringFromClass(type(of: self)), self, serialize() as NSDictionary)
    }

    /// Serializes the message into the Sentry payload dictionary.
    ///
    /// SPI keeps this out of the public snapshot. The method stays in the generated header so the
    /// Objective-C serializable category can see it.
    @_spi(Private) @objc public func serialize() -> [String: Any] {
        var serializedData: [String: Any] = ["formatted": formatted]
        if let message {
            serializedData["message"] = message
        }
        if let params {
            serializedData["params"] = params
        }
        return serializedData
    }
}
