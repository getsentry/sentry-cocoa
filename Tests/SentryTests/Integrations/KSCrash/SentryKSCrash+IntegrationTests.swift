@_spi(Private) import SentryTestUtils
@_spi(Private) @testable import Sentry
internal import KSCrashRecording
import _SentryPrivate
import Foundation
import XCTest

#if os(macOS) && !SENTRY_NO_UI_FRAMEWORK
private var integrationNSExceptionHandlerCallCount = 0
private var reinitializedNSExceptionHandlerCallCount = 0

private func integrationNSExceptionHandler(_ exception: NSException) {
    integrationNSExceptionHandlerCallCount += 1
}

private func reinitializedNSExceptionHandler(_ exception: NSException) {
    reinitializedNSExceptionHandlerCallCount += 1
}
#endif

class SentryKSCrashIntegrationTests: XCTestCase {
    private var cacheDirectoryPath: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        SentrySDKInternal.fatalDetected = false
        sentrykscrash_setSaveTransaction(nil)
        sentrykscrash_setReportPersistenceEnabled(false)
        cacheDirectoryPath = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .path
    }

    override func tearDownWithError() throws {
        SentrySDKInternal.fatalDetected = false
        sentrykscrash_setSaveTransaction(nil)
        sentrykscrash_setReportPersistenceEnabled(false)
        if FileManager.default.fileExists(atPath: cacheDirectoryPath) {
            try FileManager.default.removeItem(atPath: cacheDirectoryPath)
        }
        try super.tearDownWithError()
    }

    private func makeOptions(enableCrashHandler: Bool = true) -> Options {
        let options = Options()
        options.enableCrashHandler = enableCrashHandler
        options.cacheDirectoryPath = cacheDirectoryPath
        return options
    }

    func testInstallCrashHandler_whenHandlersCanRun_shouldEnablePersistence() throws {
        // -- Arrange --
        var persistenceEnabledWhenHandlersCanRun = false

        // -- Act --
        try SentryKSCrash.Installer.installCrashHandler {
            persistenceEnabledWhenHandlersCanRun = sentrykscrash_isReportPersistenceEnabled()
        }

        // -- Assert --
        XCTAssertTrue(persistenceEnabledWhenHandlersCanRun)
        XCTAssertTrue(sentrykscrash_isReportPersistenceEnabled())
    }

    func testInstallCrashHandler_whenInstallationFails_shouldDisablePersistence() {
        // -- Arrange --
        let expectedError = NSError(domain: "TestKSCrash", code: -1)
        var persistenceEnabledWhenHandlersCanRun = false

        // -- Act --
        XCTAssertThrowsError(
            try SentryKSCrash.Installer.installCrashHandler {
                persistenceEnabledWhenHandlersCanRun = sentrykscrash_isReportPersistenceEnabled()
                throw expectedError
            }
        ) { actualError in
            XCTAssertEqual((actualError as NSError).domain, expectedError.domain)
            XCTAssertEqual((actualError as NSError).code, expectedError.code)
        }

        // -- Assert --
        XCTAssertTrue(persistenceEnabledWhenHandlersCanRun)
        XCTAssertFalse(sentrykscrash_isReportPersistenceEnabled())
    }

    func testInstallCrashHandler_whenKSCrashIsAlreadyInstalled_shouldKeepPersistenceEnabled() throws {
        // -- Arrange --
        let alreadyInstalledError = NSError(domain: "KSCrashErrorDomain", code: 1)

        // -- Act --
        try SentryKSCrash.Installer.installCrashHandler {
            throw alreadyInstalledError
        }

        // -- Assert --
        XCTAssertTrue(sentrykscrash_isReportPersistenceEnabled())
    }

    func testConfiguredMonitors_whenManagedRuntimeBuild_shouldDisableMachAndBuiltInSignal() {
        // -- Arrange --
        let requested = SentryKSCrash.productionSafeMonitors
        let expected = requested.subtracting([.machException, .signal])

        // -- Act --
        let actual = SentryKSCrash.Installer.configuredMonitors(
            requested,
            managedRuntimeBuild: true
        )

        // -- Assert --
        XCTAssertEqual(actual, expected)
    }

    func testConfiguredMonitors_whenOrdinaryBuild_shouldPreserveRequestedMonitors() {
        // -- Arrange --
        let requested = SentryKSCrash.productionSafeMonitors

        // -- Act --
        let actual = SentryKSCrash.Installer.configuredMonitors(
            requested,
            managedRuntimeBuild: false
        )

        // -- Assert --
        XCTAssertEqual(actual, requested)
    }

    func testBuildKSCrashConfiguration_shouldConfigureKSCrashWithInstallerSettings() {
        // -- Arrange --
        let configuration = SentryKSCrash.Installer.Configuration(
            installPath: URL(fileURLWithPath: "/tmp/KSCrash/Test App", isDirectory: true),
            appName: "TestApp",
            monitors: [.machException, .signal, .cppException],
            enableMemoryIntrospection: false,
            enableSwapCxaThrow: true,
            enableSwiftAsyncStackTraces: true,
            managedRuntimeBuild: true
        )

        // -- Act --
        let actual = SentryKSCrash.Installer.buildKSCrashConfiguration(from: configuration)

        // -- Assert --
        XCTAssertEqual(actual.installPath, "/tmp/KSCrash/Test App")
        XCTAssertEqual(actual.reportStoreConfiguration.appName, "TestApp")
        XCTAssertEqual(actual.reportStoreConfiguration.reportsPath, "/tmp/KSCrash/Test App/Reports")
        XCTAssertEqual(actual.monitors, [.cppException])
        XCTAssertFalse(actual.enableMemoryIntrospection)
        XCTAssertTrue(actual.enableSwapCxaThrow)
        XCTAssertTrue(actual.enableSwiftAsyncStackTraces)
    }

    func testKSCrashQuery_whenReadBeforeInstall_shouldTrackEachInstallerLifecycle() throws {
        // -- Arrange --
        let container = SentryDependencyContainer()
        let query = container.kscrashQuery
        let configuration = SentryKSCrash.Installer.Configuration(
            installPath: URL(fileURLWithPath: cacheDirectoryPath, isDirectory: true),
            appName: "TestApp",
            monitors: [],
            enableMemoryIntrospection: false,
            enableSwapCxaThrow: false,
            enableSwiftAsyncStackTraces: false,
            managedRuntimeBuild: false
        )
        XCTAssertFalse(query.installed)

        // -- Act --
        let first = container.makeKSCrashInstaller(configuration: configuration)
        try first.installCrashHandler(using: {})

        // -- Assert --
        XCTAssertTrue(query.installed)

        // -- Act --
        first.uninstall()
        XCTAssertFalse(query.installed)
        let second = container.makeKSCrashInstaller(configuration: configuration)
        try second.installCrashHandler(using: {
            throw NSError(domain: "KSCrashErrorDomain", code: 1)
        })

        // -- Assert --
        XCTAssertNotIdentical(first, second)
        XCTAssertFalse(first.installed)
        XCTAssertTrue(query.installed)
        second.uninstall()
        XCTAssertFalse(query.installed)
    }

    func testInstall_whenCrashHandlerEnabled_shouldSendReportsWithoutDispatchingInstaller() throws {
        // -- Arrange --
        let installer = MockKSCrashInstaller()
        let deps = MockKSCrashDependencies(installer: installer)
        let options = makeOptions()

        // -- Act --
        let sut = SentryKSCrash.Integration(with: options, dependencies: deps)

        // -- Assert --
        XCTAssertNotNil(sut)
        XCTAssertEqual(installer.installInvocations.count, 1)
        XCTAssertEqual(
            try XCTUnwrap(deps.installerConfigurations.first).monitors,
            SentryKSCrash.productionSafeMonitors
        )
        XCTAssertEqual(installer.sendAllReportsInvocations.count, 1)
        XCTAssertIdentical(installer.sendAllReportsDispatchQueues.first, deps.testDispatchQueueWrapper)
        XCTAssertEqual(deps.testDispatchQueueWrapper.dispatchAsyncCalled, 0)
    }

    func testSendAllReports_whenAnotherLifecycleSchedulesDelivery_shouldKeepDeferredReportOnOriginalQueue() throws {
        // -- Arrange --
        let configuration = SentryKSCrash.Installer.Configuration(
            installPath: URL(fileURLWithPath: cacheDirectoryPath, isDirectory: true),
            appName: "TestApp",
            monitors: [],
            enableMemoryIntrospection: false,
            enableSwapCxaThrow: false,
            enableSwiftAsyncStackTraces: false,
            managedRuntimeBuild: false
        )
        let storeConfiguration = SentryKSCrash.Installer.buildKSCrashConfiguration(from: configuration).reportStoreConfiguration
        let store = try CrashReportStore(configuration: storeConfiguration)
        let reportURL = configuration.reportsPath.appendingPathComponent("TestApp-report-0000000000000001.json")
        let report = try getCrashReport(resource: "Fixtures/crash-report-1")
        try JSONSerialization.data(withJSONObject: report).write(to: reportURL)
        let flush = SentryStartupCrashFlush(idleGate: SentryReplayRecoveryIdleGate())
        let originalInstaller = SentryKSCrash.Installer(configuration: configuration, startupCrashFlush: flush, getReportStore: { store })
        let replacementInstaller = SentryKSCrash.Installer(configuration: configuration, startupCrashFlush: flush, getReportStore: { store })
        let originalQueue = TestSentryDispatchQueueWrapper()
        originalQueue.dispatchAsyncExecutesBlock = false
        let replacementQueue = TestSentryDispatchQueueWrapper()
        replacementQueue.dispatchAsyncExecutesBlock = false
        let originalSession = SentryKSCrash.ReportProcessingSession()
        let replacementSession = SentryKSCrash.ReportProcessingSession()
        let eventSink = TestEventSourceSink()
        let processor = SentryStoredCrashReportProcessor(
            inAppLogic: SentryInAppLogic(inAppIncludes: []),
            crashHandlerEventSource: SentryCrashHandlerEventSource(sink: eventSink),
            preserveCrashedSessionOnCaptureFailure: true
        )
        defer {
            originalSession.cancel()
            replacementSession.cancel()
            originalQueue.dispatchAsyncInvocations.removeAll()
            replacementQueue.dispatchAsyncInvocations.removeAll()
        }
        originalInstaller.sendAllReports(reportProcessor: processor, dispatchQueue: originalQueue, processingSession: originalSession)
        replacementInstaller.sendAllReports(reportProcessor: processor, dispatchQueue: replacementQueue, processingSession: replacementSession)
        XCTAssertEqual(store.reportIDs.map(\.int64Value), [1])
        XCTAssertEqual(originalQueue.dispatchAsyncCalled, 1)
        XCTAssertEqual(replacementQueue.dispatchAsyncCalled, 1)

        // -- Act --
        // Let the old sender reach filter selection, without timing a cancellation during decoding.
        originalQueue.invokeLastDispatchAsync()

        // -- Assert --
        XCTAssertEqual(originalQueue.dispatchAsyncCalled, 2)
        XCTAssertEqual(replacementQueue.dispatchAsyncCalled, 1)

        // -- Act --
        originalSession.cancel()
        originalQueue.invokeLastDispatchAsync()

        // -- Assert --
        XCTAssertTrue(eventSink.submittedReports.isEmpty)
        XCTAssertEqual(store.reportIDs.map(\.int64Value), [1])

        // -- Act --
        replacementQueue.invokeLastDispatchAsync() // Read the stored report.
        replacementQueue.invokeLastDispatchAsync() // Process it with the replacement session.

        // -- Assert --
        XCTAssertEqual(eventSink.submittedReports.count, 1)
        XCTAssertTrue(store.reportIDs.isEmpty)
    }

    func testInstall_whenCPPExceptionsV2IsDefault_shouldKeepCPPMonitorWithoutThrowHook() throws {
        // -- Arrange --
        let installer = MockKSCrashInstaller()
        let deps = MockKSCrashDependencies(installer: installer)
        let options = makeOptions()

        // -- Act --
        let sut = SentryKSCrash.Integration(with: options, dependencies: deps)

        // -- Assert --
        XCTAssertNotNil(sut)
        let configuration = try XCTUnwrap(deps.installerConfigurations.first)
        XCTAssertFalse(configuration.enableSwapCxaThrow)
        XCTAssertTrue(configuration.monitors.contains(.cppException))
    }

    func testInstall_whenCPPExceptionsV2IsEnabled_shouldEnableThrowHook() throws {
        // -- Arrange --
        let installer = MockKSCrashInstaller()
        let deps = MockKSCrashDependencies(installer: installer)
        let options = makeOptions()
        options.enableUnhandledCPPExceptionsV2 = true

        // -- Act --
        let sut = SentryKSCrash.Integration(with: options, dependencies: deps)

        // -- Assert --
        XCTAssertNotNil(sut)
        let configuration = try XCTUnwrap(deps.installerConfigurations.first)
        XCTAssertTrue(configuration.enableSwapCxaThrow)
        XCTAssertTrue(configuration.monitors.contains(.cppException))
    }

    func testInstall_shouldStoreRunIdOfDependenciesInUserInfo() throws {
        // -- Arrange --
        // The scope is only configured on a hub with a client.
        let originalHub = SentrySDKInternal.currentHub()
        defer { SentrySDKInternal.setCurrentHub(originalHub) }
        SentrySDKInternal.setCurrentHub(SentryHubInternal(client: TestClient(options: Options()), andScope: Scope()))
        let installer = MockKSCrashInstaller()
        let deps = MockKSCrashDependencies(installer: installer, currentRun: SentryCurrentRun(id: SentryCurrentRun.ID(rawValue: "current-run-id")))

        // -- Act --
        let sut = SentryKSCrash.Integration(with: makeOptions(), dependencies: deps)

        // -- Assert --
        withExtendedLifetime(sut) {
            let userInfo = installer.setUserInfoInvocations.first
            XCTAssertEqual(userInfo?[SentryCurrentRun.userInfoKey] as? String, "current-run-id")
        }
    }

    func testInstall_whenMemoryIntrospectionEnabled_shouldEnableMemoryIntrospection() throws {
        // -- Arrange --
        let installer = MockKSCrashInstaller()
        let deps = MockKSCrashDependencies(installer: installer)
        let options = makeOptions()
        options.enableMemoryIntrospection = true

        // -- Act --
        _ = SentryKSCrash.Integration(with: options, dependencies: deps)

        // -- Assert --
        let configuration = try XCTUnwrap(deps.installerConfigurations.first)
        XCTAssertTrue(configuration.enableMemoryIntrospection)
    }

    func testInstall_whenMemoryIntrospectionDisabled_shouldDisableMemoryIntrospection() throws {
        // -- Arrange --
        let installer = MockKSCrashInstaller()
        let deps = MockKSCrashDependencies(installer: installer)
        let options = makeOptions()
        options.enableMemoryIntrospection = false

        // -- Act --
        _ = SentryKSCrash.Integration(with: options, dependencies: deps)

        // -- Assert --
        let configuration = try XCTUnwrap(deps.installerConfigurations.first)
        XCTAssertFalse(configuration.enableMemoryIntrospection)
    }

    func testInstall_whenSwiftAsyncStacktracesEnabled_shouldEnableSwiftAsyncStackTraces() throws {
        // -- Arrange --
        let installer = MockKSCrashInstaller()
        let deps = MockKSCrashDependencies(installer: installer)
        let options = makeOptions()
        options.swiftAsyncStacktraces = true

        // -- Act --
        _ = SentryKSCrash.Integration(with: options, dependencies: deps)

        // -- Assert --
        let configuration = try XCTUnwrap(deps.installerConfigurations.first)
        XCTAssertTrue(configuration.enableSwiftAsyncStackTraces)
    }

    func testInstall_whenSwiftAsyncStacktracesDisabled_shouldDisableSwiftAsyncStackTraces() throws {
        // -- Arrange --
        let installer = MockKSCrashInstaller()
        let deps = MockKSCrashDependencies(installer: installer)
        let options = makeOptions()
        options.swiftAsyncStacktraces = false

        // -- Act --
        _ = SentryKSCrash.Integration(with: options, dependencies: deps)

        // -- Assert --
        let configuration = try XCTUnwrap(deps.installerConfigurations.first)
        XCTAssertFalse(configuration.enableSwiftAsyncStackTraces)
    }

    func testInstall_whenCrashHandlerEnabled_shouldAppendKSCrashBundleSubdirectory() {
        // -- Arrange --
        let installer = MockKSCrashInstaller()
        let deps = MockKSCrashDependencies(installer: installer)
        let options = makeOptions()
        let expectedPath = SentryKSCrash.Integration<MockKSCrashDependencies>.installPath(
            for: options.cacheDirectoryPath,
            bundleInfo: Bundle.main.infoDictionary
        )

        // -- Act --
        _ = SentryKSCrash.Integration(with: options, dependencies: deps)

        // -- Assert --
        XCTAssertEqual(deps.installerConfigurations.first?.installPath, expectedPath)
    }

    // MARK: - installPath helper

    func testInstallPath_appendsKSCrashAndBundleName() {
        // -- Arrange --
        let cacheDirectory = "/var/mobile/Containers/Data/app"
        let bundleInfo = ["CFBundleName": "MyApp"]

        // -- Act --
        let result = SentryKSCrash.Integration<MockKSCrashDependencies>.installPath(
            for: cacheDirectory,
            bundleInfo: bundleInfo
        )

        // -- Assert --
        XCTAssertEqual(result.path, "/var/mobile/Containers/Data/app/KSCrash/MyApp")
        XCTAssertTrue(result.hasDirectoryPath)
    }

    func testInstallPath_sanitizesSlashesInBundleName() {
        // -- Arrange
        let cacheDirectory = "/cache"
        let bundleInfo = ["CFBundleName": "My/App/Name"]

        // -- Act --
        let result = SentryKSCrash.Integration<MockKSCrashDependencies>.installPath(
            for: cacheDirectory,
            bundleInfo: bundleInfo
        )

        // -- Assert
        XCTAssertEqual(result.path, "/cache/KSCrash/My-App-Name")
    }

    func testInstallPath_fallsBackToUnknown_whenBundleInfoIsNil() {
        // -- Arrange --
        let cacheDirectory = "/cache"
        let bundleInfo: [String: Any]? = nil

        // -- Act --
        let result = SentryKSCrash.Integration<MockKSCrashDependencies>.installPath(
            for: cacheDirectory,
            bundleInfo: bundleInfo
        )

        // -- Assert --
        XCTAssertEqual(result.path, "/cache/KSCrash/Unknown")
    }

    func testInstallPath_fallsBackToUnknown_whenCFBundleNameKeyMissing() {
        // -- Arrange
        let cacheDirectory = "/cache"
        let bundleInfo = ["CFBundleIdentifier": "com.example.app"]

        // -- Act --
        let result = SentryKSCrash.Integration<MockKSCrashDependencies>.installPath(
            for: cacheDirectory,
            bundleInfo: bundleInfo
        )

        // -- Assert --
        XCTAssertEqual(result.path, "/cache/KSCrash/Unknown")
    }

    func testInstall_whenCrashedLastLaunch_shouldStoreCurrentSessionAsCrashedBeforeSendingReports() throws {
        let options = makeOptions()
        let dateProvider = TestCurrentDateProvider()
        let now = Date(timeIntervalSince1970: 10_000)
        dateProvider.setDate(date: now)
        let dispatchQueue = TestSentryDispatchQueueWrapper()
        let fileManager = try TestFileManager(
            options: options,
            dateProvider: dateProvider,
            dispatchQueueWrapper: dispatchQueue
        )
        fileManager.storeCurrentSession(
            SentrySession(releaseName: "1.0.0", distinctId: "test-installation")
        )

        let installer = MockKSCrashInstaller()
        installer.crashedLastLaunch = true
        installer.activeDurationSinceLastCrash = 5
        var sessionStoredBeforeSendingReports = false
        installer.onSendAllReports = {
            sessionStoredBeforeSendingReports = fileManager.readCrashedSession() != nil
                && fileManager.readCurrentSession() == nil
        }
        let deps = MockKSCrashDependencies(
            installer: installer,
            dispatchQueueWrapper: dispatchQueue,
            fileManager: fileManager,
            dateProvider: dateProvider
        )

        _ = SentryKSCrash.Integration(with: options, dependencies: deps)

        XCTAssertTrue(sessionStoredBeforeSendingReports)
        XCTAssertNil(fileManager.readCurrentSession())
        let crashedSession = try XCTUnwrap(fileManager.readCrashedSession())
        XCTAssertEqual(crashedSession.status, .crashed)
        XCTAssertEqual(
            try XCTUnwrap(crashedSession.timestamp).timeIntervalSince1970,
            now.addingTimeInterval(-5).timeIntervalSince1970,
            accuracy: 0.001
        )
    }

    func testInstall_whenPreviousCrashHasZeroActiveDuration_shouldUseCurrentDateAsCrashTimestamp() throws {
        // -- Arrange --
        let options = makeOptions()
        let dateProvider = TestCurrentDateProvider()
        let now = Date(timeIntervalSince1970: 10_000)
        dateProvider.setDate(date: now)
        let dispatchQueue = TestSentryDispatchQueueWrapper()
        let fileManager = try TestFileManager(
            options: options,
            dateProvider: dateProvider,
            dispatchQueueWrapper: dispatchQueue
        )
        fileManager.storeCurrentSession(
            SentrySession(releaseName: "1.0.0", distinctId: "test-installation")
        )
        let installer = MockKSCrashInstaller()
        installer.crashedLastLaunch = true
        installer.activeDurationSinceLastCrash = 0
        let deps = MockKSCrashDependencies(
            installer: installer,
            dispatchQueueWrapper: dispatchQueue,
            fileManager: fileManager,
            dateProvider: dateProvider
        )

        // -- Act --
        _ = SentryKSCrash.Integration(with: options, dependencies: deps)

        // -- Assert --
        let crashedSession = try XCTUnwrap(fileManager.readCrashedSession())
        XCTAssertEqual(crashedSession.status, .crashed)
        XCTAssertEqual(
            try XCTUnwrap(crashedSession.timestamp).timeIntervalSince1970,
            now.timeIntervalSince1970,
            accuracy: 0.001
        )
    }

    func testInstall_whenLastLaunchDidNotCrash_shouldKeepCurrentSession() throws {
        let options = makeOptions()
        let dateProvider = TestCurrentDateProvider()
        let dispatchQueue = TestSentryDispatchQueueWrapper()
        let fileManager = try TestFileManager(
            options: options,
            dateProvider: dateProvider,
            dispatchQueueWrapper: dispatchQueue
        )
        fileManager.storeCurrentSession(
            SentrySession(releaseName: "1.0.0", distinctId: "test-installation")
        )
        let installer = MockKSCrashInstaller()
        let deps = MockKSCrashDependencies(
            installer: installer,
            dispatchQueueWrapper: dispatchQueue,
            fileManager: fileManager,
            dateProvider: dateProvider
        )

        _ = SentryKSCrash.Integration(with: options, dependencies: deps)

        XCTAssertNotNil(fileManager.readCurrentSession())
        XCTAssertNil(fileManager.readCrashedSession())
    }

    func testInstall_whenInstallThrows_shouldReturnNil() {
        // -- Arrange --
        let installer = MockKSCrashInstaller()
        installer.shouldThrow = NSError(domain: "TestKSCrash", code: -99)
        let deps = MockKSCrashDependencies(installer: installer)
        SentryDependencyContainer.sharedInstance().kscrashQuery = SentryKSCrash.Query(installer: installer)

        // -- Act --
        let sut = SentryKSCrash.Integration(with: makeOptions(), dependencies: deps)

        // -- Assert --
        XCTAssertNil(sut)
        XCTAssertEqual(installer.sendAllReportsInvocations.count, 0)
    }

    func testUninstall_shouldCancelSessionPassedToInstaller() throws {
        // -- Arrange --
        let installer = MockKSCrashInstaller()
        let deps = MockKSCrashDependencies(installer: installer)
        let sut = try XCTUnwrap(SentryKSCrash.Integration(with: makeOptions(), dependencies: deps))
        let processingSession = try XCTUnwrap(installer.sendAllReportsProcessingSessions.first)
        XCTAssertFalse(processingSession.isCancelled)

        // -- Act --
        sut.uninstall()

        // -- Assert --
        XCTAssertTrue(processingSession.isCancelled)
    }

    #if os(macOS) && !SENTRY_NO_UI_FRAMEWORK
    func testInstall_whenOptionDisabledAndAppKitForwardsException_shouldCallInstallerHandler() throws {
        // -- Arrange --
        integrationNSExceptionHandlerCallCount = 0
        let installer = MockKSCrashInstaller()
        installer.uncaughtExceptionHandler = integrationNSExceptionHandler
        let options = makeOptions()
        options.enableUncaughtNSExceptionReporting = false
        let sut = try XCTUnwrap(
            SentryKSCrash.Integration(
                with: options,
                dependencies: MockKSCrashDependencies(installer: installer)
            )
        )
        defer {
            sut.uninstall()
            integrationNSExceptionHandlerCallCount = 0
        }
        let exception = NSException(
            name: NSExceptionName("CrashE2ENSException"),
            reason: "Crash E2E uncaught NSException",
            userInfo: ["scenario": "ns-exception"]
        )

        // -- Act --
        SentryNSExceptionCaptureHelper.report(exception)
        SentryNSExceptionCaptureHelper.reportExceptionDidFinish()

        // -- Assert --
        XCTAssertEqual(integrationNSExceptionHandlerCallCount, 1)
    }

    func testUninstall_whenAppKitForwardsException_shouldNotCallInstallerHandler() throws {
        // -- Arrange --
        integrationNSExceptionHandlerCallCount = 0
        let installer = MockKSCrashInstaller()
        installer.uncaughtExceptionHandler = integrationNSExceptionHandler
        let sut = try XCTUnwrap(
            SentryKSCrash.Integration(
                with: makeOptions(),
                dependencies: MockKSCrashDependencies(installer: installer)
            )
        )
        sut.uninstall()

        // -- Act --
        SentryNSExceptionCaptureHelper.report(
            NSException(name: .internalInconsistencyException, reason: "closed")
        )
        SentryNSExceptionCaptureHelper.reportExceptionDidFinish()

        // -- Assert --
        XCTAssertEqual(integrationNSExceptionHandlerCallCount, 0)
    }

    func testUninstall_whenNewIntegrationOwnsHandler_shouldKeepNewHandler() throws {
        // -- Arrange --
        integrationNSExceptionHandlerCallCount = 0
        reinitializedNSExceptionHandlerCallCount = 0
        let firstInstaller = MockKSCrashInstaller()
        firstInstaller.uncaughtExceptionHandler = integrationNSExceptionHandler
        let firstIntegration = try XCTUnwrap(
            SentryKSCrash.Integration(
                with: makeOptions(),
                dependencies: MockKSCrashDependencies(installer: firstInstaller)
            )
        )
        let secondInstaller = MockKSCrashInstaller()
        secondInstaller.uncaughtExceptionHandler = reinitializedNSExceptionHandler
        let secondIntegration = try XCTUnwrap(
            SentryKSCrash.Integration(
                with: makeOptions(),
                dependencies: MockKSCrashDependencies(installer: secondInstaller)
            )
        )
        defer {
            secondIntegration.uninstall()
            integrationNSExceptionHandlerCallCount = 0
            reinitializedNSExceptionHandlerCallCount = 0
        }
        firstIntegration.uninstall()

        // -- Act --
        SentryNSExceptionCaptureHelper.report(
            NSException(name: .internalInconsistencyException, reason: "reinitialized")
        )
        SentryNSExceptionCaptureHelper.reportExceptionDidFinish()

        // -- Assert --
        XCTAssertEqual(integrationNSExceptionHandlerCallCount, 0)
        XCTAssertEqual(reinitializedNSExceptionHandlerCallCount, 1)
    }
    #endif

    func testInstall_whenRestarted_shouldOwnDistinctProcessingSessions() throws {
        // -- Arrange --
        let firstInstaller = MockKSCrashInstaller()
        let firstIntegration = try XCTUnwrap(
            SentryKSCrash.Integration(
                with: makeOptions(),
                dependencies: MockKSCrashDependencies(installer: firstInstaller)
            )
        )
        let firstSession = try XCTUnwrap(firstInstaller.sendAllReportsProcessingSessions.first)

        let secondInstaller = MockKSCrashInstaller()
        let secondIntegration = try XCTUnwrap(
            SentryKSCrash.Integration(
                with: makeOptions(),
                dependencies: MockKSCrashDependencies(installer: secondInstaller)
            )
        )
        let secondSession = try XCTUnwrap(secondInstaller.sendAllReportsProcessingSessions.first)

        // -- Act --
        firstIntegration.uninstall()

        // -- Assert --
        XCTAssertNotIdentical(firstSession, secondSession)
        XCTAssertTrue(firstSession.isCancelled)
        XCTAssertFalse(secondSession.isCancelled)

        withExtendedLifetime(secondIntegration) {}
    }

    // MARK: - Last-run crash APIs

    func testInstall_whenCrashedLastLaunch_shouldSetFatalDetected() {
        // -- Arrange --
        let installer = MockKSCrashInstaller()
        installer.crashedLastLaunch = true
        let deps = MockKSCrashDependencies(installer: installer)

        // -- Act --
        _ = SentryKSCrash.Integration(with: makeOptions(), dependencies: deps)

        // -- Assert --
        XCTAssertTrue(SentrySDKInternal.fatalDetected)
    }

    func testInstall_whenDidNotCrashLastLaunch_shouldNotSetFatalDetected() {
        // -- Arrange --
        let installer = MockKSCrashInstaller()
        installer.crashedLastLaunch = false
        let deps = MockKSCrashDependencies(installer: installer)

        // -- Act --
        _ = SentryKSCrash.Integration(with: makeOptions(), dependencies: deps)

        // -- Assert --
        XCTAssertFalse(SentrySDKInternal.fatalDetected)
    }

    func testInstall_whenInstallSucceeds_shouldMarkInstallerInstalled() {
        // -- Arrange --
        let installer = MockKSCrashInstaller()
        let deps = MockKSCrashDependencies(installer: installer)
        SentryDependencyContainer.sharedInstance().kscrashQuery = SentryKSCrash.Query(installer: installer)

        // -- Act --
        _ = SentryKSCrash.Integration(with: makeOptions(), dependencies: deps)

        // -- Assert --
        XCTAssertTrue(installer.installed)
        XCTAssertTrue(SentrySDKInternal.crashReporterInstalled)
    }

    func testInstall_whenInstallThrows_shouldNotSetCrashReporterInstalled() {
        // -- Arrange
        let installer = MockKSCrashInstaller()
        installer.shouldThrow = NSError(domain: "TestKSCrash", code: -99)
        let deps = MockKSCrashDependencies(installer: installer)
        SentryDependencyContainer.sharedInstance().kscrashQuery = SentryKSCrash.Query(installer: installer)

        // -- Act --
        _ = SentryKSCrash.Integration(with: makeOptions(), dependencies: deps)

        // -- Assert --
        XCTAssertFalse(installer.installed)
        XCTAssertFalse(SentrySDKInternal.crashReporterInstalled)
    }

    func testInstall_whenCrashHandlerDisabled_shouldSkipInstall() {
        // -- Arrange --
        let installer = MockKSCrashInstaller()
        let deps = MockKSCrashDependencies(installer: installer)

        // -- Act --
        let sut = SentryKSCrash.Integration(with: makeOptions(enableCrashHandler: false), dependencies: deps)

        // -- Assert --
        XCTAssertNil(sut)
        XCTAssertTrue(installer.installInvocations.isEmpty)
        XCTAssertFalse(installer.installed)
        XCTAssertEqual(installer.sendAllReportsInvocations.count, 0)
    }

    func testUninstall_shouldClearInstallerInstalled() {
        // -- Arrange --
        let installer = MockKSCrashInstaller()
        let deps = MockKSCrashDependencies(installer: installer)
        SentryDependencyContainer.sharedInstance().kscrashQuery = SentryKSCrash.Query(installer: installer)
        let sut = SentryKSCrash.Integration(with: makeOptions(), dependencies: deps)
        XCTAssertTrue(installer.installed)
        XCTAssertTrue(SentrySDKInternal.crashReporterInstalled)

        // -- Act --
        sut?.uninstall()

        // -- Assert --
        XCTAssertEqual(installer.uninstallInvocations.count, 1)
        XCTAssertFalse(installer.installed)
        XCTAssertFalse(SentrySDKInternal.crashReporterInstalled)
    }

    func testInstall_whenCrashHandlerEnabled_shouldRetainScopeConfiguration() throws {
        // -- Arrange --
        let scope = Scope()
        let originalHub = SentrySDKInternal.currentHub()
        SentrySDKInternal.setCurrentHub(
            SentryHubInternal(client: TestClient(options: Options()), andScope: scope)
        )
        defer { SentrySDKInternal.setCurrentHub(originalHub) }

        let installer = MockKSCrashInstaller()
        let deps = MockKSCrashDependencies(installer: installer)

        // -- Act --
        let sut = try XCTUnwrap(SentryKSCrash.Integration(with: makeOptions(), dependencies: deps))
        scope.setDist("crash-e2e-dist")

        // -- Assert --
        withExtendedLifetime(sut) {
            let dist = sentrycrash_scopesync_getScope().pointee.dist
            XCTAssertEqual(dist.map { String(cString: $0) }, "\"crash-e2e-dist\"")
        }
    }

    // MARK: - Persist traces when crashing

    func testInstall_whenPersistingTracesWhenCrashingEnabled_shouldSetCallback() {
        // -- Arrange --
        let installer = MockKSCrashInstaller()
        let deps = MockKSCrashDependencies(installer: installer)
        let options = makeOptions()
        options.enablePersistingTracesWhenCrashing = true

        // -- Act --
        _ = SentryKSCrash.Integration(with: options, dependencies: deps)

        // -- Assert --
        XCTAssertTrue(sentrykscrash_hasSaveTransaction())
    }

    func testUninstall_whenPersistingTracesWhenCrashingEnabled_shouldRemoveCallback() {
        // -- Arrange --
        let installer = MockKSCrashInstaller()
        let deps = MockKSCrashDependencies(installer: installer)
        let options = makeOptions()
        options.enablePersistingTracesWhenCrashing = true
        let sut = SentryKSCrash.Integration(with: options, dependencies: deps)

        // -- Act --
        sut?.uninstall()

        // -- Assert --
        XCTAssertFalse(sentrykscrash_hasSaveTransaction())
    }

    func testInstall_whenPersistingTracesWhenCrashingDisabled_shouldNotSetCallback() {
        // -- Arrange --
        let installer = MockKSCrashInstaller()
        let deps = MockKSCrashDependencies(installer: installer)
        let options = makeOptions()
        options.enablePersistingTracesWhenCrashing = false

        // -- Act --
        _ = SentryKSCrash.Integration(with: options, dependencies: deps)

        // -- Assert --
        XCTAssertFalse(sentrykscrash_hasSaveTransaction())
    }

    func testInstall_whenPersistingTracesWhenCrashingEnabled_invokeCallback_shouldStoreTransaction() throws {
        // -- Arrange --
        let options = makeOptions()
        options.enablePersistingTracesWhenCrashing = true
        options.dsn = TestConstants.dsnAsString(username: "SentryKSCrashIntegrationTests")
        options.tracesSampleRate = 1.0

        let client = SentryClientInternal(options: options)
        defer { client?.fileManager.deleteAllEnvelopes() }
        let hub = SentryHubInternal(client: client, andScope: nil)
        let originalHub = SentrySDKInternal.currentHub()
        SentrySDKInternal.setCurrentHub(hub)
        defer { SentrySDKInternal.setCurrentHub(originalHub) }

        let installer = MockKSCrashInstaller()
        let deps = MockKSCrashDependencies(installer: installer)
        _ = SentryKSCrash.Integration(with: options, dependencies: deps)

        let transaction = SentrySDK.startTransaction(name: "Crashing", operation: "Operation", bindToScope: true)

        // -- Act --
        sentrykscrash_invokeSaveTransaction()

        // -- Assert --
        XCTAssertTrue(transaction.isFinished)

        XCTAssertEqual(1, client?.fileManager.getAllEnvelopes().count)
        let transactionEnvelopeFileContents = try XCTUnwrap(client?.fileManager.getOldestEnvelope())
        let envelope = try XCTUnwrap(SentrySerializationSwift.envelope(with: transactionEnvelopeFileContents.contents))
        XCTAssertEqual(1, envelope.items.count)
        XCTAssertEqual("transaction", envelope.items.first?.header.type)
    }

    func testInstall_whenPersistingTracesWhenCrashingEnabled_invokeCallbackWhenNoSpanOnScope_shouldNotFinishTransaction() throws {
        // -- Arrange --
        let options = makeOptions()
        options.enablePersistingTracesWhenCrashing = true
        options.dsn = TestConstants.dsnAsString(username: "SentryKSCrashIntegrationTests")
        options.tracesSampleRate = 1.0

        let client = SentryClientInternal(options: options)
        defer { client?.fileManager.deleteAllEnvelopes() }
        let hub = SentryHubInternal(client: client, andScope: nil)
        let originalHub = SentrySDKInternal.currentHub()
        SentrySDKInternal.setCurrentHub(hub)
        defer { SentrySDKInternal.setCurrentHub(originalHub) }

        let installer = MockKSCrashInstaller()
        let deps = MockKSCrashDependencies(installer: installer)
        _ = SentryKSCrash.Integration(with: options, dependencies: deps)

        let transaction = SentrySDK.startTransaction(name: "name", operation: "operation", bindToScope: true)
        SentrySDKInternal.currentHub().scope.span = nil

        // -- Act --
        sentrykscrash_invokeSaveTransaction()

        // -- Assert --
        XCTAssertFalse(transaction.isFinished)
        XCTAssertEqual(0, client?.fileManager.getAllEnvelopes().count)
    }

    func testInstall_whenPersistingTracesWhenCrashingEnabled_invokeCallbackWhenSpanOnScopeIsNotATracer_shouldStoreTransaction() throws {
        // -- Arrange --
        let options = makeOptions()
        options.enablePersistingTracesWhenCrashing = true
        options.dsn = TestConstants.dsnAsString(username: "SentryKSCrashIntegrationTests")
        options.tracesSampleRate = 1.0

        let client = SentryClientInternal(options: options)
        defer { client?.fileManager.deleteAllEnvelopes() }
        let hub = SentryHubInternal(client: client, andScope: nil)
        let originalHub = SentrySDKInternal.currentHub()
        SentrySDKInternal.setCurrentHub(hub)
        defer { SentrySDKInternal.setCurrentHub(originalHub) }

        let installer = MockKSCrashInstaller()
        let deps = MockKSCrashDependencies(installer: installer)
        _ = SentryKSCrash.Integration(with: options, dependencies: deps)

        let transaction = SentrySDK.startTransaction(name: "name", operation: "operation", bindToScope: true)
        let span = transaction.startChild(operation: "child")
        SentrySDKInternal.currentHub().scope.span = span

        // -- Act --
        sentrykscrash_invokeSaveTransaction()

        // -- Assert --
        XCTAssertEqual(1, client?.fileManager.getAllEnvelopes().count)
        let transactionEnvelopeFileContents = try XCTUnwrap(client?.fileManager.getOldestEnvelope())
        let envelope = try XCTUnwrap(SentrySerializationSwift.envelope(with: transactionEnvelopeFileContents.contents))
        XCTAssertEqual(1, envelope.items.count)
        XCTAssertEqual("transaction", envelope.items.first?.header.type)
    }
}
