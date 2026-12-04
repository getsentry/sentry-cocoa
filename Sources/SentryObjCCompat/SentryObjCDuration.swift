// swiftlint:disable missing_docs
#if SWIFT_PACKAGE && !SDK_V10
internal import SentrySwift
#else
internal import Sentry
#endif
import Foundation

@objc(SentryObjCDuration) public final class SentryObjCDuration: NSObject {
    internal let wrapped: Box<SentryDuration>

    internal init(_ wrapped: SentryDuration) {
        self.wrapped = Box(wrapped)
    }

    @objc public init(secondsComponent: Int64, attosecondsComponent: Int64) {
        self.wrapped = Box(SentryDuration(secondsComponent: secondsComponent, attosecondsComponent: attosecondsComponent))
    }

    @objc public var secondsComponent: Int64 {
        wrapped.value.components.seconds
    }

    @objc public var attosecondsComponent: Int64 {
        wrapped.value.components.attoseconds
    }

    @objc public var timeInterval: TimeInterval {
        wrapped.value.timeInterval
    }

    @objc public static func seconds(_ value: TimeInterval) -> SentryObjCDuration {
        SentryObjCDuration(.seconds(value))
    }

    @objc public static func milliseconds(_ value: Double) -> SentryObjCDuration {
        SentryObjCDuration(.milliseconds(value))
    }
}
// swiftlint:enable missing_docs
