// swiftlint:disable missing_docs
import Foundation

#if canImport(UIKit) && !SENTRY_NO_UI_FRAMEWORK
import UIKit
#endif

@objc
@_spi(Private) public final class SwiftDescriptor: NSObject {
    
    @objc
    public static func getObjectClassName(_ object: AnyObject) -> String {
        return "\(type(of: object))"
    }

    /// UIViewControllers aren't available on watchOS
#if canImport(UIKit) && !os(watchOS) && !SENTRY_NO_UI_FRAMEWORK
    @objc
    public static func getViewControllerClassName(_ object: UIViewController) -> String {
        // Avoid the potentially expensive Objective-C protocol walk for controllers without
        // a custom name getter. Keep the cast so the getter alone does not opt into customization.
        if object.responds(to: #selector(getter: SentryUIViewControllerDescriptor.sentryName)),
           let object = object as? SentryUIViewControllerDescriptor {
            return object.sentryName
        }
        return getObjectClassName(object)
    }
#endif

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
    /// Builds a description of a view without its frame.
    ///
    /// We build it ourselves instead of using `String(describing:)`, because the default `UIView`
    /// description embeds `frame = (x y; w h)`. Those coordinates can leak which key a user tapped in
    /// custom PIN/passcode views, so we never include the frame.
    @objc
    public static func getSanitizedViewDescription(_ view: UIView) -> String {
        let className = getObjectClassName(view)
        // Interpolating the pointer itself makes the Swift runtime look up three conformances
        // to find out how to print it, so we format the address the same way ourselves.
        let address = String(UInt(bitPattern: Unmanaged.passUnretained(view).toOpaque()), radix: 16)
        let pointer = "0x" + String(repeating: "0", count: max(0, 2 * MemoryLayout<UInt>.size - address.count)) + address
        var attributes: [String] = ["opaque = \(view.isOpaque)"]
        if view.isHidden {
            attributes.append("hidden = true")
        }
        return "<\(className): \(pointer); \(attributes.joined(separator: "; "))>"
    }
#endif

    @objc
    public static func getSwiftErrorDescription(_ error: Error) -> String? {
        return String(describing: error)
    }
}
// swiftlint:enable missing_docs
