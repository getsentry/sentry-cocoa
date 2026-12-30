// swiftlint:disable missing_docs
internal import _SentryPrivate
import Foundation

/// Provides crash reporting for hybrid SDKs.
public struct SentryInternalCrashApi {

    typealias Dependencies = SentryKSCrash.FatalExceptionHandlerProvider

    private let handlerProvider: Dependencies

    init(dependencies: Dependencies) {
        self.handlerProvider = dependencies
    }

    /// Whether the SDK reports unhandled C++ exceptions as C++ exceptions. Enabled by default.
    ///
    /// Disable this for runtimes that use C++ exceptions for their own control flow, such as
    /// Kotlin/Native, so the runtime can handle them first. If the process still aborts, the SDK
    /// reports the resulting `SIGABRT` instead. When disabled, `enableUnhandledCPPExceptionsV2` has
    /// no effect.
    ///
    /// Set this before starting the SDK. Changes apply on the next start, and closing the SDK
    /// doesn't reset the value.
    public var enableUnhandledCPPExceptionReporting: Bool {
        get { SentrySDKInternal.enableUnhandledCPPExceptionReporting }
        nonmutating set { SentrySDKInternal.enableUnhandledCPPExceptionReporting = newValue }
    }

    /// Writes a crash report for `exception` as a fatal, uncaught exception.
    ///
    /// Use this when a managed runtime is about to end the process because of an unhandled exception.
    /// The app counts as crashed afterwards and the crash handler stops reporting further crashes, so
    /// the caller must terminate the process after this returns. The SDK sends the report on the next
    /// launch. Any uncaught exception handler that was set before the SDK started is called too.
    ///
    /// - Parameter exception: The exception to report.
    /// - Returns: `true` if the crash handler received the exception. `false` if the crash handler isn't
    ///   running, for example because the SDK is closed or `enableCrashHandler` is `false`. Nothing is
    ///   reported then, so the caller should store the error in another way.
    public func reportFatalException(_ exception: NSException) -> Bool {
        guard let handler = handlerProvider.fatalExceptionHandler else {
            SentrySDKLog.warning("Can't report the fatal exception because the crash handler isn't running.")
            return false
        }
        handler(exception)
        return true
    }
}
// swiftlint:enable missing_docs
