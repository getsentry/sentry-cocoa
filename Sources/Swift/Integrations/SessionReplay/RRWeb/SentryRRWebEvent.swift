// swiftlint:disable missing_docs
#if hasFeature(CheckImplementationOnly)
@_implementationOnly import _SentryPrivate
#else
internal import _SentryPrivate
#endif
import Foundation

@objc
enum SentryRRWebEventType: Int {
    case none = 0
    case touch = 3
    case meta = 4
    case custom = 5
}

@objc(SentryRRWebEvent)
@_spi(Private) public protocol SentryRRWebEventProtocol: NSObjectProtocol {
    func serialize() -> [String: Any]
}

@objcMembers
@_spi(Private) public class SentryRRWebEvent: NSObject, SentryRRWebEventProtocol {
    let type: SentryRRWebEventType
    let timestamp: Date
    // Visible only for the RN SDK
    @_spi(Private) public let data: [String: Any]?
    
    init(type: SentryRRWebEventType, timestamp: Date, data: [String: Any]?) {
        self.type = type
        self.timestamp = timestamp
        self.data = data
    }
    
    public func serialize() -> [String: Any] {
        var result: [String: Any] = [
            "type": type.rawValue,
            "timestamp": SentryDateUtil.millisecondsSince1970(timestamp)
        ]
        
        if let data = data {
            result["data"] = data
        }
        
        return result
    }
}
// swiftlint:enable missing_docs
