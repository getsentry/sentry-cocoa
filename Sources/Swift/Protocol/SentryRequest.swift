#if hasFeature(CheckImplementationOnly)
@_implementationOnly import _SentryPrivate
#else
internal import _SentryPrivate
#endif
import Foundation

/// HTTP request information sent with an event.
///
/// Property access is guarded by a mutex so serialization reads one consistent snapshot.
@objc(SentryRequest)
@objcMembers
public class SentryRequest: NSObject {

    private struct State {
        var bodySize: NSNumber?
        var cookies: [String: String]?
        var headers: [String: String]?
        var fragment: String?
        var method: String?
        var queryString: String?
        var url: String?
    }

    private let state = SentryMutex(State())

    /// Optional: HTTP response body size.
    public var bodySize: NSNumber? {
        get { state.withLock { $0.bodySize } }
        set { state.withLock { $0.bodySize = newValue } }
    }

    /// Optional: Parsed cookie values.
    public var cookies: [String: String]? {
        get { state.withLock { $0.cookies } }
        set { state.withLock { $0.cookies = newValue } }
    }

    /// Optional: A dictionary of submitted headers.
    public var headers: [String: String]? {
        get { state.withLock { $0.headers } }
        set { state.withLock { $0.headers = newValue } }
    }

    /// Optional: The fragment of the request URL.
    public var fragment: String? {
        get { state.withLock { $0.fragment } }
        set { state.withLock { $0.fragment = newValue } }
    }

    /// Optional: HTTP request method.
    public var method: String? {
        get { state.withLock { $0.method } }
        set { state.withLock { $0.method = newValue } }
    }

    /// Optional: The query string component of the URL.
    public var queryString: String? {
        get { state.withLock { $0.queryString } }
        set { state.withLock { $0.queryString = newValue } }
    }

    /// Optional: The URL of the request if available.
    public var url: String? {
        get { state.withLock { $0.url } }
        set { state.withLock { $0.url = newValue } }
    }

    /// Creates an empty request.
    public override init() {
        super.init()
    }

    /// Serializes the request into the Sentry payload dictionary.
    ///
    /// SPI keeps this out of the public snapshot. The method stays in the
    /// generated header so the Objective-C serializable category can see it.
    @_spi(Private) @objc public func serialize() -> [String: Any] {
        let snapshot = state.withLock { $0 }
        var serializedData: [String: Any] = [:]

        if let bodySize = snapshot.bodySize, bodySize.intValue != 0 {
            serializedData["body_size"] = bodySize
        }
        set("cookies", snapshot.cookies, on: &serializedData)
        set("fragment", snapshot.fragment, on: &serializedData)
        if let headers = snapshot.headers {
            set(
                "headers",
                sentry_sanitize_dictionary(headers as NSDictionary),
                on: &serializedData
            )
        }
        set("method", snapshot.method, on: &serializedData)
        set("query_string", snapshot.queryString, on: &serializedData)
        set("url", snapshot.url, on: &serializedData)
        return serializedData
    }
}

private func set(_ key: String, _ value: Any?, on data: inout [String: Any]) {
    if let value {
        data[key] = value
    }
}
