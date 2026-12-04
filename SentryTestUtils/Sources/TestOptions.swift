#if SWIFT_PACKAGE && !SDK_V10
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import Foundation

@objc public final class SentryTestHangCallback: NSObject {
    @objc public static func callback(from options: Options) -> ((Event, Hint) -> Event?)? {
        options.experimental.hangs.beforeSendHang
    }
}

public extension Options {
    
    func removeAllIntegrations() {
        enableAutoSessionTracking = false
        enableWatchdogTerminationTracking = false
        enableAutoPerformanceTracing = false
        enableCrashHandler = false
        swiftAsyncStacktraces = false
        #if !SDK_V10
        enableAppHangTracking = false
        #endif // !SDK_V10
        enableGraphQLOperationTracking = false
        enableNetworkTracking = false
        enableNetworkBreadcrumbs = false
        enableCaptureFailedRequests = false
        enableAutoBreadcrumbTracking = false
        enableCoreDataTracing = false
        enableFileIOTracing = false
        #if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        enableUserInteractionTracing = false
        attachViewHierarchy = false
        enableUIViewControllerTracing = false
        #endif
        #if !SDK_V10
        enableMetrics = false
        #endif // !SDK_V10
        beforeSendMetric = { metric in metric }
        #if canImport(MetricKit) && !os(tvOS)
        #if SDK_V10
        experimental.metrickit.enabledDiagnosticReports = []
        #else
        enableMetricKit = false
        #endif // SDK_V10
        #endif
    }

    static func noIntegrations() -> Options {
        let options = Options()
        options.removeAllIntegrations()
        return options
    }
}
