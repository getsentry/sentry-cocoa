@_spi(Private) import SentryTestUtils
#if SWIFT_PACKAGE && !SDK_V10
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import _SentryPrivate
import XCTest

final class SentrySwiftIntegrationInstallerTests: XCTestCase {

    private var expectedDefaultIntegrationCount: Int {
        var count = 1 // Metrics
        #if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        count += 1 // Replay
        #endif
        #if SDK_V10
        count += 1 // App Hangs V3
        #endif
        return count
    }

    override func tearDown() {
        SentrySDKInternal.setCurrentHub(nil)

        super.tearDown()
    }

    #if !SDK_V10
    @available(*, deprecated, message: "Testing deprecated App Hang tracking option")
    func testInstall_whenV3Selected_shouldOnlyInstallV3RegardlessOfLegacySetting() throws {
        for enableLegacy in [false, true] {
            // -- Arrange --
            let options = try Options(dictionary: [
                "dsn": NSNull(),
                "hangs": ["enableV3": true]
            ])
            options.removeAllIntegrations()
            options.enableAppHangTracking = enableLegacy
            let testHub = TestHub(client: nil, andScope: nil)
            SentrySDKInternal.setCurrentHub(testHub)
            defer { testHub.removeAllIntegrations() }

            // -- Act --
            SentrySwiftIntegrationInstaller.install(with: options)

            // -- Assert --
            XCTAssertTrue(testHub.installedIntegrationNames().contains("SentryHangTrackingV3Integration"))
            XCTAssertFalse(testHub.installedIntegrationNames().contains("SentryANRTrackingIntegration"))
        }
    }
    #endif

    // We are not testing `SwiftAsyncIntegration`, but use it as an example for an installed integration
    @available(*, deprecated, message: "Testing deprecated App Hang tracking option")
    func testInstall_AddsInstalledIntegrations() throws {
        // Arrange
        let options = Options()
        options.dsn = TestConstants.dsnAsString(username: "SentrySwiftIntegrationInstallerTests")
        options.debug = true
        options.swiftAsyncStacktraces = true

        // Disable other integrations
        options.enableAutoSessionTracking = false
        options.enableAutoPerformanceTracing = false
        options.tracesSampleRate = 0
        #if !SDK_V10
        options.enableAppHangTracking = false
        #endif // !SDK_V10
        options.enableWatchdogTerminationTracking = false
        options.enableSwizzling = false
        options.enableCrashHandler = false
        #if canImport(MetricKit) && !os(tvOS)
        #if SDK_V10
        options.experimental.metrickit.enabledDiagnosticReports = []
        #else
        options.enableMetricKit = false
        #endif // SDK_V10
        #endif
        #if !SDK_V10
        // Metrics stays installed even when enableMetrics is false so manual APIs keep working.
        options.enableMetrics = false
        #endif // !SDK_V10

        let testHub = TestHub(client: nil, andScope: nil)
        SentrySDKInternal.setCurrentHub(testHub)
        defer { testHub.removeAllIntegrations() }

        // Act
        SentrySwiftIntegrationInstaller.install(with: options)

        // Assert
        let names = try XCTUnwrap(testHub.installedIntegrationNames())
        XCTAssertEqual(names.count, expectedDefaultIntegrationCount + 1)
        XCTAssertEqual(testHub.installedIntegrations().count, expectedDefaultIntegrationCount + 1)
        XCTAssertTrue(names.contains("SentrySwiftAsyncIntegration"))
        XCTAssertTrue(names.contains("SentryMetricsIntegration"))
        #if SDK_V10
        XCTAssertTrue(names.contains("SentryHangTrackingV3Integration"))
        #endif
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        XCTAssertTrue(names.contains("SentrySessionReplayIntegration"))
#endif
    }

    @available(*, deprecated, message: "Testing deprecated App Hang tracking option")
    func testInstall_WithDisabledIntegration_DoesNotAddIntegration() {
        // Arrange
        let options = Options()
        options.dsn = TestConstants.dsnAsString(username: "SentrySwiftIntegrationInstallerTests")
        options.debug = true
        options.swiftAsyncStacktraces = false
        options.experimental.hangs.beforeSendHang = { _, _ in nil }

        // Disable other integrations
        options.enableAutoSessionTracking = false
        options.enableAutoPerformanceTracing = false
        options.tracesSampleRate = 0
        #if !SDK_V10
        options.enableAppHangTracking = false
        #endif // !SDK_V10
        options.enableWatchdogTerminationTracking = false
        options.enableSwizzling = false
        options.enableCrashHandler = false
        #if canImport(MetricKit) && !os(tvOS)
        #if SDK_V10
        options.experimental.metrickit.enabledDiagnosticReports = []
        #else
        options.enableMetricKit = false
        #endif // SDK_V10
        #endif
        #if !SDK_V10
        // Metrics remains installed regardless of enableMetrics.
        options.enableMetrics = false
        #endif // !SDK_V10

        let testHub = TestHub(client: nil, andScope: nil)
        SentrySDKInternal.setCurrentHub(testHub)
        defer { testHub.removeAllIntegrations() }

        // Act
        SentrySwiftIntegrationInstaller.install(with: options)

        // Assert
        XCTAssertEqual(testHub.installedIntegrationNames().count, expectedDefaultIntegrationCount)
        #if SDK_V10
        XCTAssertTrue(testHub.installedIntegrationNames().contains("SentryHangTrackingV3Integration"))
        #endif
        XCTAssertEqual(testHub.installedIntegrations().count, expectedDefaultIntegrationCount)
    }
}
