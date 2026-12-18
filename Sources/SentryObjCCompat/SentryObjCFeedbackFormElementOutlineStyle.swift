// swiftlint:disable missing_docs
internal import Sentry
import Foundation

#if os(iOS) && !SENTRY_NO_UI_FRAMEWORK
import UIKit

@objc(SentryObjCFeedbackFormElementOutlineStyle) public final class SentryObjCFeedbackFormElementOutlineStyle: NSObject {
    internal let wrapped: SentryFeedbackThemeConfiguration.SentryFormElementOutlineStyle

    internal init(_ wrapped: SentryFeedbackThemeConfiguration.SentryFormElementOutlineStyle) {
        self.wrapped = wrapped
    }

    @objc public override init() {
        self.wrapped = SentryFeedbackThemeConfiguration.SentryFormElementOutlineStyle()
    }

    @objc public init(color: UIColor, cornerRadius: CGFloat, outlineWidth: CGFloat) {
        self.wrapped = SentryFeedbackThemeConfiguration.SentryFormElementOutlineStyle(
            color: color,
            cornerRadius: cornerRadius,
            outlineWidth: outlineWidth
        )
    }

    @objc public var color: UIColor {
        get { wrapped.color }
        set { wrapped.color = newValue }
    }

    @objc public var cornerRadius: CGFloat {
        get { wrapped.cornerRadius }
        set { wrapped.cornerRadius = newValue }
    }

    @objc public var outlineWidth: CGFloat {
        get { wrapped.outlineWidth }
        set { wrapped.outlineWidth = newValue }
    }
}
#endif

// swiftlint:enable missing_docs
