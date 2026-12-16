// swiftlint:disable missing_docs
#if hasFeature(CheckImplementationOnly)
@_implementationOnly import _SentryPrivate
#else
internal import _SentryPrivate
#endif
import Foundation

@_spi(Private) @objc public final class SentryEnabledFeaturesBuilder: NSObject {

    // swiftlint:disable cyclomatic_complexity function_body_length
    @objc public static func getEnabledFeatures(options: Options?) -> [String] {
        // When changing the list of tracked features, make sure to update the corresponding dashboard too.
        // https://sentryio.cloud.looker.com/dashboards/1820
        guard let options = options else {
            return []
        }
        var features: [String] = []

        // -- Feature: Errors --
        let enableUnhandledCPPExceptionsV2 = options.enableUnhandledCPPExceptionsV2
        if enableUnhandledCPPExceptionsV2 {
            features.append("unhandledCPPExceptionsV2")
        }
        if options.swiftAsyncStacktraces {
            features.append("swiftAsyncStacktraces")
        }
        if options.enablePersistingTracesWhenCrashing {
            features.append("persistingTracesWhenCrashing")
        }
        if options.enableScopePersistence {
            features.append("scopePersistence")
        }
        if options.maxFeatureFlags != defaultMaxScopeFeatureFlags {
            // Only tracking if modified from the default
            features.append("maxFeatureFlags")
        }

        // -- Feature: Mobile Vitals --
        #if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        features.append("standaloneAppStartTracing")
        #endif // os(iOS) || os(tvOS) || os(visionOS)
        if options.enableTimeToFullDisplayTracing {
            features.append("timeToFullDisplayTracing")
        }

        // -- Feature: File I/O --
        if options.enableDataSwizzling {
            features.append("dataSwizzling")
        }
        if options.enableFileManagerSwizzling {
            features.append("fileManagerSwizzling")
        }

        // -- Feature: Network I/O --
        if options.enableCaptureFailedRequests {
            features.append("captureFailedRequests")
        }
        if options.enableGraphQLOperationTracking {
            features.append("graphQLOperationTracking")
        }

        // -- Feature: WebView --
        #if canImport(WebKit) && (os(iOS) || os(macOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        // Only the automatic propagation is an option. The per-WebView helper is reported through
        // the installed integrations instead.
        if options.webViewTracing != nil {
            features.append("webViewTracing")
        }
        #endif // canImport(WebKit) && (os(iOS) || os(macOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK

        // -- Feature: Metrics --
        features.append("metrics")

        // -- Feature: Screenshots --
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        if options.screenshot.enableFastViewRendering {
            features.append("screenshotFastViewRendering")
        }
#endif // (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK

        // -- Feature: Session Replay --
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        if options.sessionReplay.enableViewRendererV2 {
            // We keep the old name for backwards compatibility of the telemetry data.
            features.append("experimentalViewRenderer")
        }
        if options.sessionReplay.enableFastViewRendering {
            features.append("fastViewRendering")
        }
        if options.sessionReplay.networkDetailHasUrls {
            features.append("replayNetworkDetails")
        }
#endif // (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK

        // -- Feature: UIViewController Tracing --
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        if options.enableUIViewControllerInitSwizzling {
            features.append("uiViewControllerInitSwizzling")
        }
#endif // (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK

        // -- Feature: View Hierarchy --
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        if options.attachViewHierarchy {
            features.append("viewHierarchy")
        }
#endif

        // --- Experimental Features ---
        #if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        features.append("watchdogTerminationsV2")
        #endif

        if options.experimental.enableNewURLLoaderSwizzling {
            features.append("newURLLoaderSwizzling")
        }
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
#if !targetEnvironment(macCatalyst)
        // Frames are only tracked with a UIUpdateLink where it's available, so the feature is only
        // reported where it's in use. The condition for frames tracking matches the one of
        // SentryFramesTrackingIntegration.
        let isFramesTrackingEnabled = SentrySDKInternal.framesTrackingMeasurementHybridSDKMode
            || (options.enableAutoPerformanceTracing && options.isTracingEnabled)
        if #available(iOS 18.0, tvOS 18.0, visionOS 2.0, *), isFramesTrackingEnabled {
            features.append("uiUpdateLinkFramesTracking")
        }
#endif // !targetEnvironment(macCatalyst)
#endif // (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        // Matches where SentryMetricKitIntegration is installed, so the features are only reported
        // where MetricKit reports are in use.
#if os(iOS) || os(macOS) || os(visionOS)
        let metricKitOptions = options.metrickit
        if !metricKitOptions.enabledDiagnosticReports.isEmpty {
            features.append("metricKitDiagnosticReports")
        }
        if !metricKitOptions.enabledMetricReports.isEmpty {
            features.append("metricKitMetricReports")
        }
        // Keep the existing feature name for telemetry. It describes the configuration, not the event payload.
        if metricKitOptions.enabledDiagnosticReports.contains(.hang) {
            features.append("metricKitHangFlamegraphAttachment")
        }
#endif // os(iOS) || os(macOS) || os(visionOS)

        return features
    }
    // swiftlint:enable cyclomatic_complexity function_body_length
}
// swiftlint:enable missing_docs
