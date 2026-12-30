@_spi(Private) @testable import Sentry
internal import KSCrashRecording
internal import KSCrashRecordingCore
import XCTest

final class SentryKSCrashCPPExceptionMonitorTests: XCTestCase {
    override func tearDown() {
        SentrySDK.internal.crash.enableUnhandledCPPExceptionReporting = true
        super.tearDown()
    }

    func testInstall_whenCPPExceptionReportingIsDefault_shouldEnableCPPMonitor() throws {
        // -- Arrange --
        let deps = MockKSCrashDependencies(installer: MockKSCrashInstaller())

        // -- Act --
        let sut = SentryKSCrash.Integration(with: makeOptions(), dependencies: deps)

        // -- Assert --
        XCTAssertNotNil(sut)
        XCTAssertTrue(try XCTUnwrap(deps.installerConfigurations.first).enableCPPExceptionMonitor)
    }

    func testInstall_whenCPPExceptionReportingIsDisabled_shouldDisableCPPMonitorAndThrowHook() throws {
        // -- Arrange --
        let deps = MockKSCrashDependencies(installer: MockKSCrashInstaller())
        let options = makeOptions()
        SentrySDK.internal.crash.enableUnhandledCPPExceptionReporting = false
        options.enableUnhandledCPPExceptionsV2 = true

        // -- Act --
        let sut = SentryKSCrash.Integration(with: options, dependencies: deps)

        // -- Assert --
        XCTAssertNotNil(sut)
        let configuration = try XCTUnwrap(deps.installerConfigurations.first)
        XCTAssertFalse(configuration.enableCPPExceptionMonitor)
        XCTAssertFalse(configuration.enableSwapCxaThrow)
        // The monitor must stay registered, so a later SDK start can enable it again.
        XCTAssertTrue(configuration.monitors.contains(.cppException))
    }

    func testInstall_whenReinstalledAfterEnablingCPPExceptionReporting_shouldEnableCPPMonitor() {
        // -- Arrange --
        let deps = MockKSCrashDependencies(installer: MockKSCrashInstaller())
        SentrySDK.internal.crash.enableUnhandledCPPExceptionReporting = false
        let first = SentryKSCrash.Integration(with: makeOptions(), dependencies: deps)
        first?.uninstall()

        // -- Act --
        SentrySDK.internal.crash.enableUnhandledCPPExceptionReporting = true
        let second = SentryKSCrash.Integration(with: makeOptions(), dependencies: deps)

        // -- Assert --
        XCTAssertNotNil(second)
        XCTAssertEqual(deps.installerConfigurations.map(\.enableCPPExceptionMonitor), [false, true])
    }

    func testSetMonitor_whenToggled_shouldForwardStateToMonitor() {
        // -- Arrange --
        var isEnabled = true
        withUnsafeMutablePointer(to: &isEnabled) { state in
            var api = KSCrashMonitorAPI()
            api.context = UnsafeMutableRawPointer(state)
            api.setEnabled = { enabled, context in
                context?.assumingMemoryBound(to: Bool.self).pointee = enabled
            }

            // -- Act & Assert --
            SentryKSCrash.Installer.setMonitor(&api, enabled: false)
            XCTAssertFalse(state.pointee)

            SentryKSCrash.Installer.setMonitor(&api, enabled: true)
            XCTAssertTrue(state.pointee)
        }
    }

    private func makeOptions() -> Options {
        let options = Options()
        options.enableCrashHandler = true
        options.cacheDirectoryPath = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .path
        return options
    }
}
