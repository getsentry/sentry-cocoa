// swiftlint:disable missing_docs
internal import Sentry
import Foundation

@objc public enum SentryObjCFeedbackSource: Int {
    case widget = 0, custom
}

extension SentryObjCFeedbackSource {
    init(_ underlying: SentryFeedback.SentryFeedbackSource) {
        switch underlying {
        case .widget: self = .widget
        case .custom, .other: self = .custom
        }
    }
    var underlying: SentryFeedback.SentryFeedbackSource {
        switch self {
        case .widget: return .widget
        case .custom: return .custom
        }
    }
}

// swiftlint:enable missing_docs
