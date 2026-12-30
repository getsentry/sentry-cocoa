// swiftlint:disable missing_docs
internal import Sentry
import Foundation

@objc(SentryObjCInternalCrashApi) public final class SentryObjCInternalCrashApi: NSObject {
    private let wrapped: Box<SentryInternalCrashApi>

    internal init(_ wrapped: SentryInternalCrashApi) {
        self.wrapped = Box(wrapped)
    }

    @objc public var enableUnhandledCPPExceptionReporting: Bool {
        get { wrapped.value.enableUnhandledCPPExceptionReporting }
        set { wrapped.value.enableUnhandledCPPExceptionReporting = newValue }
    }

    @objc public func reportFatalException(_ exception: NSException) -> Bool {
        wrapped.value.reportFatalException(exception)
    }
}
// swiftlint:enable missing_docs
