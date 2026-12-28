internal import _SentryPrivate
import Foundation

/// Mechanism metadata usually carries error codes reported by the runtime or operating system,
/// along with a platform-dependent interpretation of those codes.
///
/// See https://develop.sentry.dev/sdk/event-payloads/exception/#meta-information.
@objc(SentryMechanismContext)
@objcMembers
public class MechanismContext: NSObject {

    /// Information on the POSIX signal.
    ///
    /// On Apple systems, signals also carry a code in addition to the signal number describing the
    /// signal in more detail. On Linux, this code does not exist.
    public var signal: [String: Any]?

    /// A Mach exception on Apple systems comprising a code triple and optional descriptions.
    public var machException: [String: Any]?

    /// Sentry uses the `NSError` domain and code for grouping. Only domain and code are serialized.
    public var error: SentryNSError?

    /// The deleted header declared this initializer and left `+new` available.
    /// `MechanismContextDecodable` calls it. A `required` initializer would add a subclass
    /// requirement the header did not have.
    public override init() {
        super.init()
    }

    /// Serializes the mechanism metadata into the Sentry payload dictionary.
    ///
    /// `@_spi(Private)` keeps this method out of the published API dump. `@objc` leaves it
    /// visible to the Objective-C category that adopts the internal serializable protocol.
    /// That protocol stays off this class so the public Swift interface does not expose it.
    @_spi(Private) @objc public func serialize() -> [String: Any] {
        var serializedData: [String: Any] = [:]
        if let sanitized = sentry_sanitize_dictionary(signal as NSDictionary?) {
            serializedData["signal"] = sanitized
        }
        if let sanitized = sentry_sanitize_dictionary(machException as NSDictionary?) {
            serializedData["mach_exception"] = sanitized
        }
        if let serializedError = error?.serialize() {
            serializedData["ns_error"] = serializedError
        }
        return serializedData
    }
}
