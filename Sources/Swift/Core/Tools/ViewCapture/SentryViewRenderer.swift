// swiftlint:disable missing_docs
#if canImport(UIKit) && !SENTRY_NO_UI_FRAMEWORK
#if os(iOS) || os(tvOS) || os(visionOS)

import UIKit

@objc @_spi(Private) public protocol SentryViewRenderer {
    func render(view: UIView) -> UIImage
}

/// A renderer that can leave the pixel work of a capture to a background thread.
protocol SentryDeferredViewRenderer: SentryViewRenderer {
    /// Captures the current appearance of the view. Must be called on the main thread.
    ///
    /// - Returns: A closure that creates the image and can be called from any thread.
    func renderDeferred(view: UIView) -> () -> UIImage
}

#endif // os(iOS) || os(tvOS)
#endif // canImport(UIKit) && !SENTRY_NO_UI_FRAMEWORK
// swiftlint:enable missing_docs
