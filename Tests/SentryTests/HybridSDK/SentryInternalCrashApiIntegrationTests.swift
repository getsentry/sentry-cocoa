#if SWIFT_PACKAGE
@_spi(Private) @testable import Sentry
#else
@testable import Sentry
#endif
import SentryTestUtils
import XCTest

final class SentryInternalCrashApiIntegrationTests: XCTestCase {

    override func tearDown() {
        SentrySDK.internal.crash.enableUnhandledCPPExceptionReporting = true
        SentrySDK.close()
        super.tearDown()
    }

    func testEnableUnhandledCPPExceptionReporting_whenDisabled_shouldKeepValueAfterClose() {
        // -- Arrange --
        XCTAssertTrue(SentrySDK.internal.crash.enableUnhandledCPPExceptionReporting)

        // -- Act --
        SentrySDK.internal.crash.enableUnhandledCPPExceptionReporting = false
        SentrySDK.close()

        // -- Assert --
        XCTAssertFalse(SentrySDK.internal.crash.enableUnhandledCPPExceptionReporting)
    }

    func testReportFatalException_whenCrashHandlerDisabled_shouldReturnFalse() {
        // -- Arrange --
        SentrySDK.start { options in
            options.dsn = TestConstants.dsnForTestCase(type: SentryInternalCrashApiIntegrationTests.self)
            options.enableCrashHandler = false
        }

        // -- Act & Assert --
        XCTAssertFalse(SentrySDK.internal.crash.reportFatalException(NSException(name: .genericException, reason: "fatal", userInfo: nil)))
    }

    func testFatalExceptionHandler_whenInstallerUninstalled_shouldBeNil() throws {
        // -- Arrange --
        let container = SentryDependencyContainer()
        let installer = container.makeKSCrashInstaller(configuration: .init(
            installPath: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
            appName: "Test",
            monitors: SentryKSCrash.productionSafeMonitors,
            enableMemoryIntrospection: false,
            enableSwapCxaThrow: false,
            enableSwiftAsyncStackTraces: false,
            managedRuntimeBuild: false
        ))
        XCTAssertNil(container.fatalExceptionHandler)
        try installer.install()
        XCTAssertNotNil(container.fatalExceptionHandler)

        // -- Act --
        installer.uninstall()

        // -- Assert --
        // KSCrash itself keeps the handler, so checking it alone would lose the crash.
        XCTAssertNotNil(installer.uncaughtExceptionHandler)
        XCTAssertNil(container.fatalExceptionHandler)
    }
}
