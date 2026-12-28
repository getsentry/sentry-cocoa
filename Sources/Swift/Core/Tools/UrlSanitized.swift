// swiftlint:disable missing_docs
import Foundation

@objcMembers
@_spi(Private) public final class UrlSanitized: NSObject {

    // MARK: - Constants

    static let SENSITIVE_DATA_SUBSTITUTE = "[Filtered]"

    /// Values are filtered when their key contains any of these terms, ignoring case.
    /// See https://develop.sentry.dev/sdk/foundations/client/data-collection/#sensitive-denylist
    private static let sensitiveTerms = [
        "auth", "token", "secret", "password", "passwd", "pwd", "key", "jwt", "bearer",
        "sso", "saml", "csrf", "xsrf", "credentials", "session", "sid", "identity"
    ]

    // MARK: - Properties

    private let wrapped: URL

    // MARK: - Initializers

    public init(URL url: URL) {
        self.wrapped = url
    }

    // MARK: - Accessors

    public var sanitizedUrl: String? {
        guard var components else { return nil }

        components.queryItems = nil
        components.fragment = nil

        return decodedString(from: components)
    }

    public var sanitizedBaseUrl: String? {
        guard var components else { return nil }

        components.queryItems = nil
        components.fragment = nil

        return decodedString(from: components)
    }

    public var query: String? {
        guard let components, components.query != nil, let encodedQuery = components.percentEncodedQuery else {
            return nil
        }
        return decoded(filterPairs(encodedQuery[...]))
    }

    public var queryItems: [URLQueryItem]? {
        components?.queryItems?.map { item in
            guard item.value != nil, Self.isSensitive(name: item.name) else {
                return item
            }
            return URLQueryItem(name: item.name, value: Self.SENSITIVE_DATA_SUBSTITUTE)
        }
    }

    public var fragment: String? {
        guard let components, components.fragment != nil,
              let encodedFragment = components.percentEncodedFragment else {
            return nil
        }
        // Hash routes put their query after a "?", for example "#/callback?token=abc".
        guard let querySeparator = encodedFragment.firstIndex(of: "?") else {
            return decoded(filterPairs(encodedFragment[...]))
        }
        let route = encodedFragment[...querySeparator]
        return decoded(route + filterPairs(encodedFragment[encodedFragment.index(after: querySeparator)...]))
    }

    // MARK: - Helpers

    private func decodedString(from components: URLComponents) -> String? {
        guard let string = components.string else { return nil }
        return decoded(string)
    }

    private func decoded(_ string: String) -> String {
        string.removingPercentEncoding ?? string
    }

    /// Filters the values of `key=value` pairs with a sensitive key and keeps any other text.
    /// Expects percent-encoded text, so separators inside a value don't split it.
    private func filterPairs(_ pairs: Substring) -> String {
        pairs.split(separator: "&", omittingEmptySubsequences: false).map { pair -> String in
            guard let separator = pair.firstIndex(of: "=") else {
                return String(pair)
            }
            let encodedName = String(pair[..<separator])
            guard Self.isSensitive(name: decoded(encodedName)) else {
                return String(pair)
            }
            return "\(encodedName)=\(Self.SENSITIVE_DATA_SUBSTITUTE)"
        }.joined(separator: "&")
    }

    private static func isSensitive(name: String) -> Bool {
        let lowercasedName = name.lowercased()
        return sensitiveTerms.contains { lowercasedName.contains($0) }
    }

    private var components: URLComponents? {
        // Due to a bug in iOS 17 where storing the URLComponents in an optional property will cause the
        // `components.password = "[Filtered]"` to be reverted to the actual password by `components.queryItems = nil`
        // the components are NOT stored and always created on access.
        guard var components = URLComponents(url: wrapped, resolvingAgainstBaseURL: false) else {
            return nil
        }

        if components.user != nil {
            components.user = UrlSanitized.SENSITIVE_DATA_SUBSTITUTE
        }
        if components.password != nil {
            components.password = UrlSanitized.SENSITIVE_DATA_SUBSTITUTE
        }

        return components
    }

}
// swiftlint:enable missing_docs
