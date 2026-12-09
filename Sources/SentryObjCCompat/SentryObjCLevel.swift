// swiftlint:disable missing_docs
#if SWIFT_PACKAGE && !SENTRY_BUILD_XCFRAMEWORK
internal import SentrySwift
#else
internal import Sentry
#endif
import Foundation

@objc public enum SentryObjCLevel: UInt {
    case none = 0, debug, info, warning, error, fatal
}

extension SentryObjCLevel {
    init(_ underlying: SentryLevel) {
        self = SentryObjCLevel(rawValue: underlying.rawValue) ?? .none
    }
    var underlying: SentryLevel {
        SentryLevel(rawValue: rawValue) ?? .none
    }
}

// swiftlint:enable missing_docs
