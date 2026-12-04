// swiftlint:disable missing_docs
#if SWIFT_PACKAGE && !SDK_V10
internal import SentrySwift
#else
internal import Sentry
#endif
import Foundation

@objc(SentryObjCExperimentalOptions) public final class SentryObjCExperimentalOptions: NSObject {
    internal let wrapped: SentryExperimentalOptions

    internal init(_ wrapped: SentryExperimentalOptions) {
        self.wrapped = wrapped
    }

    @objc public override init() {
        self.wrapped = SentryExperimentalOptions()
    }

    @objc public var metrickit: SentryObjCMetricKitOptions {
        SentryObjCMetricKitOptions(wrapped.metrickit)
    }

    @objc public var hangs: SentryObjCHangOptions {
        SentryObjCHangOptions(wrapped.hangs)
    }

    #if !SDK_V10
    @objc public var enableUnhandledCPPExceptionsV2: Bool {
        get { wrapped.enableUnhandledCPPExceptionsV2 }
        set { wrapped.enableUnhandledCPPExceptionsV2 = newValue }
    }
    #endif // !SDK_V10

    @objc public var enableNewURLLoaderSwizzling: Bool {
        get { wrapped.enableNewURLLoaderSwizzling }
        set { wrapped.enableNewURLLoaderSwizzling = newValue }
    }

    #if !SDK_V10
    @objc public var enableWatchdogTerminationsV2: Bool {
        get { wrapped.enableWatchdogTerminationsV2 }
        @available(*, deprecated, message: "enableWatchdogTerminationsV2 is deprecated and will be removed in v10, where the improved watchdog termination tracking mechanism is enabled by default.")
        set { wrapped.enableWatchdogTerminationsV2 = newValue }
    }
    #endif

    @objc public var enableUIViewControllerInitSwizzling: Bool {
        get { wrapped.enableUIViewControllerInitSwizzling }
        set { wrapped.enableUIViewControllerInitSwizzling = newValue }
    }

    #if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
    @objc public var enableUIUpdateLinkFramesTracking: Bool {
        get { wrapped.enableUIUpdateLinkFramesTracking }
        set { wrapped.enableUIUpdateLinkFramesTracking = newValue }
    }
    #endif // (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
}

// swiftlint:enable missing_docs
