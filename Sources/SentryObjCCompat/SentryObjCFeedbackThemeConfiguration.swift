// swiftlint:disable missing_docs
internal import Sentry
import Foundation

#if os(iOS) && !SENTRY_NO_UI_FRAMEWORK
import UIKit

@objc(SentryObjCFeedbackThemeConfiguration) public final class SentryObjCFeedbackThemeConfiguration: NSObject {
    internal let wrapped: SentryFeedbackThemeConfiguration

    internal init(_ wrapped: SentryFeedbackThemeConfiguration) {
        self.wrapped = wrapped
    }

    @objc public override init() {
        self.wrapped = SentryFeedbackThemeConfiguration()
    }

    @objc public var fontFamily: String? {
        get { wrapped.fontFamily }
        set { wrapped.fontFamily = newValue }
    }

    @objc public var foreground: UIColor {
        get { wrapped.foreground }
        set { wrapped.foreground = newValue }
    }

    @objc public var background: UIColor {
        get { wrapped.background }
        set { wrapped.background = newValue }
    }

    @objc public var submitForeground: UIColor {
        get { wrapped.submitForeground }
        set { wrapped.submitForeground = newValue }
    }

    @objc public var submitBackground: UIColor {
        get { wrapped.submitBackground }
        set { wrapped.submitBackground = newValue }
    }

    @objc public var buttonForeground: UIColor {
        get { wrapped.buttonForeground }
        set { wrapped.buttonForeground = newValue }
    }

    @objc public var buttonBackground: UIColor {
        get { wrapped.buttonBackground }
        set { wrapped.buttonBackground = newValue }
    }

    @objc public var errorColor: UIColor {
        get { wrapped.errorColor }
        set { wrapped.errorColor = newValue }
    }

    @objc public var outlineStyle: SentryObjCFeedbackFormElementOutlineStyle {
        get { SentryObjCFeedbackFormElementOutlineStyle(wrapped.outlineStyle) }
        set { wrapped.outlineStyle = newValue.wrapped }
    }

    @objc public var inputBackground: UIColor {
        get { wrapped.inputBackground }
        set { wrapped.inputBackground = newValue }
    }

    @objc public var inputForeground: UIColor {
        get { wrapped.inputForeground }
        set { wrapped.inputForeground = newValue }
    }
}
#endif

// swiftlint:enable missing_docs
