@_spi(Private) @testable import Sentry
import XCTest

final class SentryEnabledFeaturesBuilderTests: XCTestCase {

    func testDefaultFeatures() throws {
        // -- Arrange --
        let options = Options()

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
    #if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        var expected = ["swiftAsyncStacktraces", "scopePersistence", "standaloneAppStartTracing", "dataSwizzling", "fileManagerSwizzling", "captureFailedRequests", "metrics", "experimentalViewRenderer", "uiViewControllerInitSwizzling", "watchdogTerminationsV2"]
    #else
        var expected = ["swiftAsyncStacktraces", "scopePersistence", "dataSwizzling", "fileManagerSwizzling", "captureFailedRequests", "metrics"]
    #endif
    #if os(iOS) || os(macOS) || os(visionOS)
        expected.append("metricKitDiagnosticReports")
    #endif
        XCTAssertEqual(features, expected)
    }

    func testEnableScopePersistence_whenEnabled_shouldAddFeature() {
        // -- Arrange --
        let options = Options()
        options.enableScopePersistence = true

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertTrue(features.contains("scopePersistence"))
    }

    func testEnableScopePersistence_whenDisabled_shouldNotAddFeature() {
        // -- Arrange --
        let options = Options()
        options.enableScopePersistence = false

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertFalse(features.contains("scopePersistence"))
    }

    func testEnableAllFeatures() throws {
        // -- Arrange --
        let options = Options()
        options.enableTimeToFullDisplayTracing = true
        options.swiftAsyncStacktraces = true

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertTrue(features.contains("captureFailedRequests"))
        XCTAssertTrue(features.contains("timeToFullDisplayTracing"))
        XCTAssertTrue(features.contains("swiftAsyncStacktraces"))
    }

    func testEnableCaptureFailedRequests_isEnabled_shouldAddFeature() throws {
        // -- Arrange --
        let options = Options()
        options.enableCaptureFailedRequests = true

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertTrue(features.contains("captureFailedRequests"))
    }

    func testEnableCaptureFailedRequests_isDisabled_shouldNotAddFeature() throws {
        // -- Arrange --
        let options = Options()
        options.enableCaptureFailedRequests = false

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertFalse(features.contains("captureFailedRequests"))
    }

    func testEnableTimeToFullDisplayTracing_isDisabled_shouldNotAddFeature() throws {
        // -- Arrange --
        let options = Options()
        options.enableTimeToFullDisplayTracing = false

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertFalse(features.contains("timeToFullDisplayTracing"))
    }

    func testSwiftAsyncStacktraces_isDisabled_shouldNotAddFeature() throws {
        // -- Arrange --
        let options = Options()
        options.swiftAsyncStacktraces = false

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertFalse(features.contains("swiftAsyncStacktraces"))
    }

    func testEnablePersistingTracesWhenCrashing() {
        // -- Arrange --
        let options = Options()
        options.enablePersistingTracesWhenCrashing = true

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertTrue(features.contains("persistingTracesWhenCrashing"))
    }

    func testEnablePersistingTracesWhenCrashing_isDisabled_shouldNotAddFeature() {
        // -- Arrange --
        let options = Options()
        options.enablePersistingTracesWhenCrashing = false

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertFalse(features.contains("persistingTracesWhenCrashing"))
    }

    func testGetEnabledFeatures_optionsAreNil_shouldReturnEmptyArray() {
        // -- Act --
        let result = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: nil)

        // -- Assert --
        XCTAssertEqual(result, [])
    }

    func testEnableViewRendererV2_isEnabled_shouldAddFeature() throws {
#if os(iOS)
        // -- Arrange --
        let options = Options()
        options.sessionReplay.enableViewRendererV2 = true

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertTrue(features.contains("experimentalViewRenderer"))
#else
        throw XCTSkip("Test not supported on this platform")
#endif
    }

    func testEnableViewRendererV2_isNotEnabled_shouldAddFeature() throws {
#if os(iOS)
        // -- Arrange --
        let options = Options()
        options.sessionReplay.enableViewRendererV2 = false

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertFalse(features.contains("experimentalViewRenderer"))
#else
        throw XCTSkip("Test not supported on this platform")
#endif
    }

    func testEnableFastViewRendering_isEnabled_shouldAddFeature() throws {
#if os(iOS)
        // -- Arrange --
        let options = Options()
        options.sessionReplay.enableFastViewRendering = true

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertTrue(features.contains("fastViewRendering"))
#else
        throw XCTSkip("Test not supported on this platform")
#endif
    }

    func testEnableFastViewRendering_isDisabled_shouldNotAddFeature() throws {
#if os(iOS)
        // -- Arrange --
        let options = Options()
        options.sessionReplay.enableFastViewRendering = false

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertFalse(features.contains("fastViewRendering"))
#else
        throw XCTSkip("Test not supported on this platform")
#endif
    }

    func testNetworkDetailHasUrls_withAllowUrls_shouldAddFeature() throws {
#if os(iOS)
        // -- Arrange --
        let options = Options()
        options.sessionReplay.networkDetailAllowUrls = ["https://api.example.com"]

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertTrue(features.contains("replayNetworkDetails"))
#else
        throw XCTSkip("Test not supported on this platform")
#endif
    }

    func testNetworkDetailHasUrls_withoutAllowUrls_shouldNotAddFeature() throws {
#if os(iOS)
        // -- Arrange --
        let options = Options()
        options.sessionReplay.networkDetailAllowUrls = []

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertFalse(features.contains("replayNetworkDetails"))
#else
        throw XCTSkip("Test not supported on this platform")
#endif
    }

    func testEnableDataSwizzling_isEnabled_shouldAddFeature() throws {
        // -- Arrange --
        let options = Options()
        options.enableDataSwizzling = true

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertTrue(features.contains("dataSwizzling"))
    }

    func testEnableDataSwizzling_isDisabled_shouldNotAddFeature() throws {
        // -- Arrange --
        let options = Options()
        options.enableDataSwizzling = false

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertFalse(features.contains("dataSwizzling"))
    }

    func testEnableFileManagerSwizzling_isEnabled_shouldAddFeature() throws {
        // -- Arrange --
        let options = Options()
        options.enableFileManagerSwizzling = true

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertTrue(features.contains("fileManagerSwizzling"))
    }

    func testEnableFileManagerSwizzling_isDisabled_shouldNotAddFeature() throws {
        // -- Arrange --
        let options = Options()
        options.enableFileManagerSwizzling = false

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertFalse(features.contains("fileManagerSwizzling"))
    }

    func testEnableNewURLLoaderSwizzling_whenEnabled_shouldAddFeature() {
        // -- Arrange --
        let options = Options()
        options.experimental.enableNewURLLoaderSwizzling = true

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertTrue(features.contains("newURLLoaderSwizzling"))
    }

    func testEnableNewURLLoaderSwizzling_whenDisabled_shouldNotAddFeature() {
        // -- Arrange --
        let options = Options()
        options.experimental.enableNewURLLoaderSwizzling = false

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertFalse(features.contains("newURLLoaderSwizzling"))
    }

    func testEnableUnhandledCPPExceptionsV2_shouldAddFeature() throws {
        // -- Arrange --
        let options = Options()
        options.enableUnhandledCPPExceptionsV2 = true

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertTrue(features.contains("unhandledCPPExceptionsV2"))
    }

    func testEnableUnhandledCPPExceptionsV2_isDisabled_shouldNotAddFeature() throws {
        // -- Arrange --
        let options = Options()
        options.enableUnhandledCPPExceptionsV2 = false

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertFalse(features.contains("unhandledCPPExceptionsV2"))
    }

    #if os(iOS) || os(macOS) || os(visionOS)
    func testMetricKitDiagnosticReports_whenNotEmpty_shouldAddFeature() {
        // -- Arrange --
        let options = Options()
        options.metrickit.enabledDiagnosticReports = [.crash]

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertTrue(features.contains("metricKitDiagnosticReports"))
        XCTAssertFalse(features.contains("metricKitMetricReports"))
    }

    func testMetricKitDiagnosticReports_whenEmpty_shouldNotAddFeature() {
        // -- Arrange --
        let options = Options()
        options.metrickit.enabledDiagnosticReports = []

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertFalse(features.contains("metricKitDiagnosticReports"))
    }

    func testMetricKitMetricReports_whenNotEmpty_shouldAddFeature() {
        // -- Arrange --
        let options = Options()
        options.metrickit.enabledDiagnosticReports = []
        options.metrickit.enabledMetricReports = .all

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertTrue(features.contains("metricKitMetricReports"))
        XCTAssertFalse(features.contains("metricKitDiagnosticReports"))
    }

    func testMetricKitMetricReports_whenEmpty_shouldNotAddFeature() {
        // -- Arrange --
        let options = Options()
        options.metrickit.enabledMetricReports = []

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertFalse(features.contains("metricKitMetricReports"))
    }

    func testMetricKitHangReportingMode_whenFlamegraphAttachment_shouldAddFeature() {
        // -- Arrange --
        let options = Options()
        options.metrickit.hangReportingMode = .flamegraphAttachment

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertTrue(features.contains("metricKitHangFlamegraphAttachment"))
    }

    func testMetricKitHangReportingMode_whenFlamegraphAttachmentAndHangReportsDisabled_shouldNotAddFeature() {
        // -- Arrange --
        let options = Options()
        options.metrickit.enabledDiagnosticReports = [.cpuException]
        options.metrickit.hangReportingMode = .flamegraphAttachment

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertFalse(features.contains("metricKitHangFlamegraphAttachment"))
    }
    #else
    func testMetricKitFeatures_whenMetricKitIntegrationUnavailable_shouldNotAddFeatures() {
        // -- Arrange --
        let options = Options()
        options.metrickit.hangReportingMode = .flamegraphAttachment

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertFalse(features.contains { $0.hasPrefix("metricKit") })
    }
    #endif // os(iOS) || os(macOS) || os(visionOS)

    func testMetricKitHangReportingMode_whenLegacy_shouldNotAddFeature() {
        // -- Arrange --
        let options = Options()
        options.metrickit.hangReportingMode = .legacy

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertFalse(features.contains("metricKitHangFlamegraphAttachment"))
    }

    func testEnableGraphQLOperationTracking_whenEnabled_shouldAddFeature() {
        // -- Arrange --
        let options = Options()
        options.enableGraphQLOperationTracking = true

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertTrue(features.contains("graphQLOperationTracking"))
    }

    func testEnableGraphQLOperationTracking_whenDisabled_shouldNotAddFeature() {
        // -- Arrange --
        let options = Options()
        options.enableGraphQLOperationTracking = false

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertFalse(features.contains("graphQLOperationTracking"))
    }

    func testWebViewTracing_whenSet_shouldAddFeature() throws {
#if canImport(WebKit) && (os(iOS) || os(macOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        // -- Arrange --
        let options = Options()
        options.webViewTracing = SentryWebViewTracingOptions(allowedHosts: ["example.com"])

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertTrue(features.contains("webViewTracing"))
#else
        throw XCTSkip("WebView tracing is not available on this platform")
#endif
    }

    func testWebViewTracing_whenDefault_shouldNotAddFeature() {
        // -- Arrange --
        let options = Options()

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertFalse(features.contains("webViewTracing"))
    }

    func testEnableUnhandledCPPExceptionsV2_whenDefault_shouldNotAddFeature() {
        // -- Arrange --
        let options = Options()

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertFalse(options.enableUnhandledCPPExceptionsV2)
        XCTAssertFalse(features.contains("unhandledCPPExceptionsV2"))
    }

    func testEnableUnhandledCPPExceptionsV2_whenOptionIsDisabled_shouldRemoveFeature() {
        // -- Arrange --
        let options = Options()
        options.enableUnhandledCPPExceptionsV2 = true
        XCTAssertTrue(SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options).contains("unhandledCPPExceptionsV2"))

        // -- Act --
        options.enableUnhandledCPPExceptionsV2 = false

        // -- Assert --
        XCTAssertFalse(SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options).contains("unhandledCPPExceptionsV2"))
    }

    func testMaxFeatureFlags_isModified_shouldAddFeature() throws {
        // -- Arrange --
        let options = Options()
        options.maxFeatureFlags = 200

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertTrue(features.contains("maxFeatureFlags"))
    }

    func testMaxFeatureFlags_whenDefault_shouldNotAddFeature() throws {
        // -- Arrange --
        let options = Options()

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertFalse(features.contains("maxFeatureFlags"))
    }

    func testEnableStandaloneAppStartTracing_isEnabled_shouldAddFeature() throws {
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        // -- Arrange --
        let options = Options()

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertTrue(features.contains("standaloneAppStartTracing"))
#else
        throw XCTSkip("Test not supported on this platform")
#endif
    }

    @available(*, deprecated, message: "Testing deprecated watchdog terminations V2 option")
    func testWatchdogTerminationsV2_shouldAddFeature() throws {
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        // -- Arrange --
        let options = Options()

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertTrue(features.contains("watchdogTerminationsV2"))
#else
        throw XCTSkip("Test not supported on this platform")
#endif
    }

    func testEnableUIViewControllerInitSwizzling_isEnabled_shouldAddFeature() throws {
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        // -- Arrange --
        let options = Options()
        options.enableUIViewControllerInitSwizzling = true

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertTrue(features.contains("uiViewControllerInitSwizzling"))
#else
        throw XCTSkip("Test not supported on this platform")
#endif
    }

    func testEnableUIViewControllerInitSwizzling_isDisabled_shouldNotAddFeature() throws {
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        // -- Arrange --
        let options = Options()
        options.enableUIViewControllerInitSwizzling = false

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertFalse(features.contains("uiViewControllerInitSwizzling"))
#else
        throw XCTSkip("Test not supported on this platform")
#endif
    }

    func testEnableUIViewControllerInitSwizzling_whenDefault_shouldAddFeature() throws {
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        // -- Arrange --
        let options = Options()

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertTrue(features.contains("uiViewControllerInitSwizzling"))
#else
        throw XCTSkip("Test not supported on this platform")
#endif
    }

    func testUIUpdateLinkFramesTracking_whenFramesTrackingEnabled_shouldAddFeature() throws {
#if (os(iOS) || os(tvOS) || os(visionOS)) && !targetEnvironment(macCatalyst)
        guard #available(iOS 18.0, tvOS 18.0, visionOS 2.0, *) else {
            throw XCTSkip("UIUpdateLink is not available on this OS version")
        }

        // -- Arrange --
        let options = Options()
        options.tracesSampleRate = 1

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertTrue(features.contains("uiUpdateLinkFramesTracking"))
#else
        throw XCTSkip("Test not supported on this platform")
#endif
    }

    func testUIUpdateLinkFramesTracking_whenHybridSDKMode_shouldAddFeature() throws {
#if (os(iOS) || os(tvOS) || os(visionOS)) && !targetEnvironment(macCatalyst)
        guard #available(iOS 18.0, tvOS 18.0, visionOS 2.0, *) else {
            throw XCTSkip("UIUpdateLink is not available on this OS version")
        }

        // -- Arrange --
        let original = SentrySDK.internal.performance.framesTrackingHybridSDKMode
        SentrySDK.internal.performance.framesTrackingHybridSDKMode = true
        defer { SentrySDK.internal.performance.framesTrackingHybridSDKMode = original }
        let options = Options()
        options.enableAutoPerformanceTracing = false

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertTrue(features.contains("uiUpdateLinkFramesTracking"))
#else
        throw XCTSkip("Test not supported on this platform")
#endif
    }

    func testUIUpdateLinkFramesTracking_whenTracingDisabled_shouldNotAddFeature() throws {
        // -- Arrange --
        let options = Options()
        options.tracesSampleRate = 0

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertFalse(features.contains("uiUpdateLinkFramesTracking"))
    }

    func testUIUpdateLinkFramesTracking_whenAutoPerformanceTracingDisabled_shouldNotAddFeature() throws {
        // -- Arrange --
        let options = Options()
        options.tracesSampleRate = 1
        options.enableAutoPerformanceTracing = false

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertFalse(features.contains("uiUpdateLinkFramesTracking"))
    }

    func testUIUpdateLinkFramesTracking_whenFramesTrackingEnabledWhereUnsupported_shouldNotAddFeature() throws {
#if os(iOS) || os(tvOS) || os(visionOS)
#if !targetEnvironment(macCatalyst)
        if #available(iOS 18.0, tvOS 18.0, visionOS 2.0, *) {
            throw XCTSkip("UIUpdateLink is available on this OS version")
        }
#endif

        // -- Arrange --
        let options = Options()
        options.tracesSampleRate = 1

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertFalse(features.contains("uiUpdateLinkFramesTracking"))
#else
        throw XCTSkip("Test not supported on this platform")
#endif
    }

    func testAttachViewHierarchy_isEnabled_shouldAddFeature() throws {
#if os(iOS)
        // -- Arrange --
        let options = Options()
        options.attachViewHierarchy = true

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertTrue(features.contains("viewHierarchy"))
#else
        throw XCTSkip("Test not supported on this platform")
#endif
    }

    func testAttachViewHierarchy_isDisabled_shouldNotAddFeature() throws {
#if os(iOS)
        // -- Arrange --
        let options = Options()
        options.attachViewHierarchy = false

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertFalse(features.contains("viewHierarchy"))
#else
        throw XCTSkip("Test not supported on this platform")
#endif
    }

    func testScreenshotFastViewRendering_isEnabled_shouldAddFeature() throws {
#if os(iOS)
        // -- Arrange --
        let options = Options()
        options.screenshot.enableFastViewRendering = true

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertTrue(features.contains("screenshotFastViewRendering"))
#else
        throw XCTSkip("Test not supported on this platform")
#endif
    }

    func testScreenshotFastViewRendering_isDisabled_shouldNotAddFeature() throws {
#if os(iOS)
        // -- Arrange --
        let options = Options()
        options.screenshot.enableFastViewRendering = false

        // -- Act --
        let features = SentryEnabledFeaturesBuilder.getEnabledFeatures(options: options)

        // -- Assert --
        XCTAssertFalse(features.contains("screenshotFastViewRendering"))
#else
        throw XCTSkip("Test not supported on this platform")
#endif
    }
}
