// swiftlint:disable missing_docs
internal import _SentryPrivate
import Foundation

/// Provides crash reporting configuration for hybrid SDKs.
public struct SentryInternalCrashApi {

    init() {}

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
}
// swiftlint:enable missing_docs
