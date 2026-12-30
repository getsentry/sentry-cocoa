import Foundation

/// Sentry representation of an `NSError` to send to Sentry.
@objc(SentryNSError)
@objcMembers
public class SentryNSError: NSObject {

    /// The domain of an `NSError`.
    public var domain: String

    /// The error code of an `NSError`.
    public var code: Int

    /// Initializes `SentryNSError` and sets the domain and code.
    ///
    /// - Parameters:
    ///   - domain: The domain of an `NSError`.
    ///   - code: The error code of an `NSError`.
    @objc(initWithDomain:code:)
    public init(domain: String, code: Int) {
        self.domain = domain
        self.code = code
        super.init()
    }

    // Matches SENTRY_NO_INIT. Private so the generated header marks -init and
    // +new unavailable without making this the Objective-C designated initializer.
    // The override keeps inheritsConvenienceInitializers in the API dump.
    @available(*, unavailable)
    private override init() {
        fatalError("init() is unavailable")
    }

    /// Serializes the error domain and code into the Sentry payload dictionary.
    ///
    /// `@_spi(Private)` keeps this method out of the published API dump. `@objc` leaves it
    /// visible to the Objective-C category that adopts the internal serializable protocol.
    /// That protocol stays off this class so the public Swift interface does not expose it.
    @_spi(Private) @objc public func serialize() -> [String: Any] {
        ["domain": domain, "code": code]
    }
}
