// swiftlint:disable missing_docs
#if hasFeature(CheckImplementationOnly)
@_implementationOnly import _SentryPrivate
#else
internal import _SentryPrivate
#endif

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
import UIKit

@_spi(Private) public typealias SentrySwizzleSendActionCallback = (String, Any?, Any?, UIEvent?) -> Void

#if DEBUG
protocol SentrySwizzleWrapperProtocol {
    func swizzleSendAction(_ callback: @escaping SentrySwizzleSendActionCallback, forKey key: String)
    func removeSwizzleSendAction(forKey key: String)
}
extension SentrySwizzleWrapper: SentrySwizzleWrapperProtocol {}
#else
typealias SentrySwizzleWrapperProtocol = SentrySwizzleWrapper
#endif

@_spi(Private) @objc public class SentrySwizzleWrapper: NSObject {
    
    static var sentrySwizzleSendActionCallbacks = [String: SentrySwizzleSendActionCallback]()
    
    public func swizzleSendAction(_ callback: @escaping SentrySwizzleSendActionCallback, forKey key: String) {
        Self.sentrySwizzleSendActionCallbacks[key] = callback
        SentrySDKLog.debug("Swizzling sendAction for \(key)")

        if Self.sentrySwizzleSendActionCallbacks.count != 1 {
            return
        }

        SentrySwizzleWrapperHelper.swizzle { action, target, sender, event in
            Self.sendActionCalled(action, target: target, sender: sender, event: event)
        }
    }
    
    /// For testing. We want the swizzling block above to call a static function to avoid having a block
    /// reference to an instance of this class.
    static func sendActionCalled(_ action: Selector, target: Any?, sender: Any?, event: UIEvent?) {
        for callback in Self.sentrySwizzleSendActionCallbacks.values {
            callback(String(cString: sel_getName(action)), target, sender, event)
        }
    }

    public func removeSwizzleSendAction(forKey key: String) {
        Self.sentrySwizzleSendActionCallbacks.removeValue(forKey: key)
    }
    
    func removeAllCallbacks() {
        Self.sentrySwizzleSendActionCallbacks.removeAll()
    }
    
    // For test purposes
    static func hasCallbacks() -> Bool {
        return sentrySwizzleSendActionCallbacks.count > 0
    }
}
#endif
// swiftlint:enable missing_docs
