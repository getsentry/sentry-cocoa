internal import _SentryPrivate
import Foundation

private enum Error: Swift.Error {
    case jsonConversionError
}

final class SentryURLRequestFactory {
    
    private static let serverVersionString = "7"
    private static let requestTimeout: TimeInterval = 15
    
    static func envelopeRequest(with dsn: SentryDsn, data: Data, compressBody: Bool = true) throws -> URLRequest {
        let apiURL = dsn.getEnvelopeEndpoint()
        let authHeader = Self.newAuthHeader(url: dsn.url)
        
        return try Self.envelopeRequest(with: apiURL, data: data, authHeader: authHeader, compressBody: compressBody)
    }
    
    /// - Parameter compressBody: Pass `false` for payloads that are already compressed. The body is
    ///   then sent as is, without a `Content-Encoding` header.
    static func envelopeRequest(with url: URL, data: Data, authHeader: String?, compressBody: Bool = true) throws -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: Self.requestTimeout)
        
        request.httpMethod = "POST"
        
        if let authHeader = authHeader {
            request.setValue(authHeader, forHTTPHeaderField: "X-Sentry-Auth")
        }
        request.setValue("application/x-sentry-envelope", forHTTPHeaderField: "Content-Type")
        request.setValue("\(SentryMeta.sdkName)/\(SentryMeta.versionString)", forHTTPHeaderField: "User-Agent")

        if compressBody {
            do {
                request.httpBody = try SentryBrotliCompression.compress(data)
                request.setValue("br", forHTTPHeaderField: "Content-Encoding")
            } catch {
                SentrySDKLog.log(message: "Failed to compress envelope request body: \(error)", andLevel: .error)
                throw error
            }
        } else {
            request.httpBody = data
        }
        
        SentrySDKLog.log(message: "Constructed request: \(self)", andLevel: .debug)
        return request
    }
    
    private static func newHeaderPart(key: String, value: Any) -> String {
        return "\(key)=\(value)"
    }
    
    private static func newAuthHeader(url: URL) -> String {
        var string = "Sentry "
        string += newHeaderPart(key: "sentry_version", value: serverVersionString) + ","
        string += newHeaderPart(key: "sentry_client", value: "\(SentryMeta.sdkName)/\(SentryMeta.versionString)") + ","
        string += newHeaderPart(key: "sentry_key", value: url.user ?? "")
        
        if let password = url.password {
            string += "," + newHeaderPart(key: "sentry_secret", value: password)
        }
        
        return string
    }
}
