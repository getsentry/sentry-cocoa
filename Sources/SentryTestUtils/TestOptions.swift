#if SWIFT_PACKAGE && !SENTRY_BUILD_XCFRAMEWORK
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import Foundation

public extension Options {
    
    func removeAllIntegrations() {
        enableAutoSessionTracking = false
        enableWatchdogTerminationTracking = false
        enableAutoPerformanceTracing = false
        enableCrashHandler = false
        swiftAsyncStacktraces = false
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
        beforeSendMetric = { metric in metric }
        #if canImport(MetricKit) && !os(tvOS)
        experimental.metrickit.enabledDiagnosticReports = []
        #endif
    }

    static func noIntegrations() -> Options {
        let options = Options()
        options.removeAllIntegrations()
        return options
    }
}
