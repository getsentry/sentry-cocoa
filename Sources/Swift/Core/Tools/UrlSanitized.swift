// swiftlint:disable missing_docs
import Foundation

@objcMembers
@_spi(Private) public final class UrlSanitized: NSObject {

    // MARK: - Constants

    static let SENSITIVE_DATA_SUBSTITUTE = "[Filtered]"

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
        components?.query
    }

    public var queryItems: [URLQueryItem]? {
        components?.queryItems
    }

    public var fragment: String? {
        components?.fragment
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

        return components
    }

}
// swiftlint:enable missing_docs
