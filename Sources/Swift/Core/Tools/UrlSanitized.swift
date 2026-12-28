// swiftlint:disable missing_docs
import Foundation

@objcMembers
@_spi(Private) public final class UrlSanitized: NSObject {

    // MARK: - Constants

    static let SENSITIVE_DATA_SUBSTITUTE = "[Filtered]"

    // MARK: - Properties

    private let wrapped: URL
    private let urlQueryParamsBehavior: SentryDataCollection.KeyValueCollectionBehavior

    // MARK: - Initializers

    public init(URL url: URL, options: SentryDataCollection.Options) {
        self.wrapped = url
        self.urlQueryParamsBehavior = options.urlQueryParams
    }

    @_spi(Private) @objc(initWithURL:options:)
    public convenience init(URL url: URL, options: SentryDataCollectionObjCOptions) {
        self.init(URL: url, options: options.wrapped)
    }

    // MARK: - Accessors

    public var sanitizedUrl: String? {
        guard var components else { return nil }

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
        components?.query
    }

    public var queryItems: [URLQueryItem]? {
        components?.queryItems
    }

    public var fragment: String? {
        guard urlQueryParamsBehavior != .off, let components, components.fragment != nil,
              let encodedFragment = components.percentEncodedFragment else {
            return nil
        }

        let filteredFragment = filterFragment(encodedFragment)
        return filteredFragment.removingPercentEncoding ?? filteredFragment
    }

    // MARK: - Helpers

    private func decodedString(from components: URLComponents) -> String? {
        guard let string = components.string else { return nil }
        return string.removingPercentEncoding ?? string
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

        filterQueryItems(&components)

        return components
    }

    /// Filters `key=value` pairs like query parameters and keeps any other text, such as anchors and hash routes.
    /// Expects a percent-encoded fragment, so separators inside a value don't split it.
    private func filterFragment(_ fragment: String) -> String {
        let route: Substring
        let pairs: Substring
        if let querySeparator = fragment.firstIndex(of: "?") {
            route = fragment[...querySeparator]
            pairs = fragment[fragment.index(after: querySeparator)...]
        } else {
            route = ""
            pairs = fragment[...]
        }

        let filteredPairs = pairs.split(separator: "&", omittingEmptySubsequences: false).map { pair -> String in
            guard let separator = pair.firstIndex(of: "=") else {
                return String(pair)
            }
            let encodedName = String(pair[..<separator])
            let name = encodedName.removingPercentEncoding ?? encodedName
            let value = String(pair[pair.index(after: separator)...])
            let filteredValue = SentryDataCollection.KeyValueFilter.filter(
                [name: value],
                behavior: urlQueryParamsBehavior
            )[name] ?? Self.SENSITIVE_DATA_SUBSTITUTE
            return "\(encodedName)=\(filteredValue)"
        }
        return route + filteredPairs.joined(separator: "&")
    }

    private func filterQueryItems(_ components: inout URLComponents) {
        guard components.percentEncodedQuery != nil else {
            return
        }

        if urlQueryParamsBehavior == .off {
            components.queryItems = nil
            return
        }

        guard components.query != nil, let queryItems = components.queryItems else {
            // If the query is set but cannot be parsed into query items, it is considered unparseable.
            // This can happen if the query contains invalid percent encoding or other malformed data.
            // In this case, we cannot filter individual query items, so we replace the entire query with
            // a placeholder to indicate that sensitive data has been filtered.
            components.queryItems = [URLQueryItem(name: Self.SENSITIVE_DATA_SUBSTITUTE, value: nil)]
            return
        }

        components.queryItems = queryItems.map { item in
            let originalValue = item.value ?? ""
            let filteredValue = SentryDataCollection.KeyValueFilter.filter(
                [item.name: originalValue],
                behavior: urlQueryParamsBehavior
            )[item.name]

            return URLQueryItem(
                name: item.name,
                value: filteredValue == originalValue ? item.value : filteredValue
            )
        }
    }
}
// swiftlint:enable missing_docs
