import Foundation

// This is needed because a file that only contains an @objc extension will get automatically stripped out
// in static builds. We need to either use the -all_load linker flag (which has downsides of app size increases)
// or make sure that every file containing objc categories/extensions also have a concrete type that
// is referenced.
// swiftlint:disable:next missing_docs
@_spi(Private) @objc public final class PlaceholderReplayNetworkDetailsClass: NSObject { }

extension SentryReplayNetworkDetails {
    /// Sets request details from raw body data.
    @objc
    public func setRequest(
        size: NSNumber?,
        bodyData: Data?,
        contentType: String?,
        allHeaders: [String: Any]?,
        configuredHeaders: [String]?
    ) {
        let headers = Self.extractHeaders(from: allHeaders, matching: configuredHeaders)
        let request = Detail(
            size: size,
            body: bodyData.flatMap { Body(data: $0, contentType: contentType) },
            headers: headers
        )
        state.withLock { $0.request = request }
    }

    /// Sets response details from raw body data.
    @objc
    public func setResponse(
        statusCode: Int,
        size: NSNumber?,
        bodyData: Data?,
        contentType: String?,
        allHeaders: [String: Any]?,
        configuredHeaders: [String]?
    ) {
        let headers = Self.extractHeaders(from: allHeaders, matching: configuredHeaders)
        let response = Detail(
            size: size,
            body: bodyData.flatMap { Body(data: $0, contentType: contentType) },
            headers: headers
        )
        state.withLock {
            $0.statusCode = NSNumber(value: statusCode)
            $0.response = response
        }
    }

    static func extractHeaders(
        from sourceHeaders: [String: Any]?,
        matching configuredHeaders: [String]?
    ) -> [String: String] {
        guard let sourceHeaders, let configuredHeaders else { return [:] }

        var extracted = [String: String]()
        for configured in configuredHeaders {
            let lowered = configured.lowercased()
            for (key, value) in sourceHeaders where key.lowercased() == lowered {
                extracted[key] = (value as? String) ?? "\(value)"
                break
            }
        }
        return extracted
    }

    /// Serializes to dictionary for inclusion in breadcrumb data.
    @objc public func serialize() -> [String: Any] {
        var result = [String: Any]()
        result["method"] = method
        state.withLock { state in
            result["statusCode"] = state.statusCode
            result["requestBodySize"] = state.request?.size
            result["responseBodySize"] = state.response?.size
            result["request"] = state.request?.serialize()
            result["response"] = state.response?.serialize()
        }
        return result
    }
}
