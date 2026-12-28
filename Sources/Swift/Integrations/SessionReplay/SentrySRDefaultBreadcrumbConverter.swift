// swiftlint:disable missing_docs
internal import _SentryPrivate
import Foundation

@objc
@_spi(Private) public protocol SentryReplayBreadcrumbConverter: NSObjectProtocol {
    func convert(from breadcrumb: Breadcrumb) -> SentryRRWebEventProtocol?
}

extension SentryReplayBreadcrumbConverter {
    func convert(_ breadcrumbs: [Breadcrumb], from: Date, until: Date) -> [any SentryRRWebEventProtocol] {
        var filteredResult: [Breadcrumb] = []
        var lastNavigationTime = from.addingTimeInterval(-1)

        for breadcrumb in breadcrumbs {
            guard let time = breadcrumb.timestamp, time >= from && time < until else {
                continue
            }

            // Skip child view controller navigation breadcrumbs emitted within 50ms of the last one.
            if breadcrumb.type == "navigation" {
                if time.timeIntervalSince(lastNavigationTime) < 0.05 { continue }
                lastNavigationTime = time
            }
            filteredResult.append(breadcrumb)
        }

        return filteredResult.compactMap(convert(from:))
    }
}

@objcMembers
@_spi(Private) public class SentrySRDefaultBreadcrumbConverter: NSObject, SentryReplayBreadcrumbConverter {
    
    private let supportedNetworkData = Set<String>([
        Breadcrumb.DataKey.HTTP.statusCode,
        Breadcrumb.DataKey.HTTP.method,
        Breadcrumb.DataKey.HTTP.responseBodySize,
        Breadcrumb.DataKey.HTTP.requestBodySize,
        Breadcrumb.DataKey.HTTP.query,
        Breadcrumb.DataKey.HTTP.fragment]
    )
    
    /**
     * This function will convert the SDK breadcrumbs to session replay breadcrumbs in a format that the front-end understands.
     * Any deviation in the information will cause the breadcrumb or the information itself to be discarded
     * in order to avoid unknown behavior in the front-end.
     */
    public func convert(from breadcrumb: Breadcrumb) -> SentryRRWebEventProtocol? {
        guard let timestamp = breadcrumb.timestamp else { return nil }
        if breadcrumb.category == Breadcrumb.Category.http {
            return networkSpan(breadcrumb)
        } else if breadcrumb.type == "navigation" {
            return navigationBreadcrumb(breadcrumb)
        } else if breadcrumb.category == Breadcrumb.Category.touch {
            return SentryRRWebBreadcrumbEvent(timestamp: timestamp, category: "ui.tap", message: breadcrumb.message)
        } else if breadcrumb.type == "connectivity" && breadcrumb.category == Breadcrumb.Category.deviceConnectivity {
            guard let networkType = breadcrumb.data?[Breadcrumb.DataKey.DeviceConnectivity.connectivity] as? String, !networkType.isEmpty  else { return nil }
            return SentryRRWebBreadcrumbEvent(timestamp: timestamp, category: "device.connectivity", data: ["state": networkType])
        } else if let action = breadcrumb.data?[Breadcrumb.DataKey.DeviceEvent.action] as? String, action == "BATTERY_STATE_CHANGE" {
            var data = breadcrumb.data?.filter({ item in item.key == Breadcrumb.DataKey.DeviceEvent.batteryLevel || item.key == Breadcrumb.DataKey.DeviceEvent.batteryPlugged }) ?? [:]
            
            data["charging"] = data[Breadcrumb.DataKey.DeviceEvent.batteryPlugged]
            data[Breadcrumb.DataKey.DeviceEvent.batteryPlugged] = nil
            
            return SentryRRWebBreadcrumbEvent(timestamp: timestamp,
                                              category: "device.battery",
                                              data: data)
        }
        
        let level = breadcrumb.level
        return SentryRRWebBreadcrumbEvent(timestamp: timestamp, category: breadcrumb.category, message: breadcrumb.message, level: level, data: breadcrumb.data)
    }
    
    private func navigationBreadcrumb(_ breadcrumb: Breadcrumb) -> SentryRRWebBreadcrumbEvent? {
        guard let timestamp = breadcrumb.timestamp else { return nil }
        
        if breadcrumb.category == Breadcrumb.Category.appLifecycle {
            guard let state = breadcrumb.data?[Breadcrumb.DataKey.AppLifecycle.state] else { return nil }
            return SentryRRWebBreadcrumbEvent(timestamp: timestamp, category: "app.\(state)")
        } else if let position = breadcrumb.data?[Breadcrumb.DataKey.DeviceOrientation.position] as? String, breadcrumb.category == Breadcrumb.Category.deviceOrientation {
            return SentryRRWebBreadcrumbEvent(timestamp: timestamp, category: "device.orientation", data: ["position": position])
        } else {
            if let to = breadcrumb.data?[Breadcrumb.DataKey.UILifecycle.screen] as? String {
                return SentryRRWebBreadcrumbEvent(timestamp: timestamp, category: "navigation", message: to, data: ["to": to])
            } else {
                return nil
            }
        }
    }
    
    private func networkSpan(_ breadcrumb: Breadcrumb) -> SentryRRWebSpanEvent? {
        guard let timestamp = breadcrumb.timestamp,
              let description = breadcrumb.data?[Breadcrumb.DataKey.HTTP.url] as? String,
              let startTimestamp = breadcrumb.data?[Breadcrumb.DataKey.HTTP.requestStart] as? Date
        else { return nil }
        var data = [String: Any]()
        
        breadcrumb.data?.forEach({ (key, value) in
            guard supportedNetworkData.contains(key) else { return }
            let newKey = key.replacingOccurrences(of: "http.", with: "")
            data[newKey.snakeToCamelCase()] = value
        })
        
        // Serialize here (not when creating the breadcrumb) to give completionHandler time to
        // populate response data before setState(.completed) triggers breadcrumb creation.
        if let networkDetails = breadcrumb.data?[SentryReplayNetworkDetails.replayNetworkDetailsKey] as? SentryReplayNetworkDetails {
            addNetworkDetails(from: networkDetails.serialize(), to: &data)
        }
        
        // We don't have end of the request in the breadcrumb.
        return SentryRRWebSpanEvent(timestamp: startTimestamp, endTimestamp: timestamp, operation: "resource.http", description: description, data: data)
    }
    
    // Network details show up after selecting a request from the 'Network' tab of a session replay
    // If any fields here are not populated, the UI will silently omit them but not report any error.
    private func addNetworkDetails(from networkData: [String: Any], to data: inout [String: Any]) {
        // Add top-level network metadata
        if let method = networkData["method"] as? String {
            data["method"] = method
        }
        if let statusCode = networkData["statusCode"] as? NSNumber {
            data["statusCode"] = statusCode
        }
        if let requestBodySize = networkData["requestBodySize"] as? NSNumber {
            data["requestBodySize"] = requestBodySize
        }
        if let responseBodySize = networkData["responseBodySize"] as? NSNumber {
            data["responseBodySize"] = responseBodySize
        }
        
        // Process request and response details using shared logic
        if let request = networkData["request"] as? [String: Any] {
            if let requestData = processRequestOrResponseData(request), !requestData.isEmpty {
                data["request"] = requestData
            }
        }
        
        if let response = networkData["response"] as? [String: Any] {
            if let responseData = processRequestOrResponseData(response), !responseData.isEmpty {
                data["response"] = responseData
            }
        }
    }
    
    private func processRequestOrResponseData(_ sourceData: [String: Any]) -> [String: Any]? {
        var result = [String: Any]()
        
        if let size = sourceData["size"] as? NSNumber {
            result["size"] = size
        }
        
        if let body = sourceData["body"] as? [String: Any] {
            if let bodyContent = body["body"] {
                result["body"] = bodyContent
            }
            if let warnings = body["warnings"] as? [String], !warnings.isEmpty {
                result["_meta"] = ["warnings": warnings]
            }
        }
        
        if let headers = sourceData["headers"] as? [String: String], !headers.isEmpty {
            result["headers"] = headers
        }

        if let cookies = sourceData["cookies"] as? [String: String], !cookies.isEmpty {
            result["cookies"] = cookies
        }
        
        return result.isEmpty ? nil : result
    }
}
// swiftlint:enable missing_docs
