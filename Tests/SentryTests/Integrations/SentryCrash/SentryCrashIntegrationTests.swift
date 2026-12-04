// swiftlint:disable file_length
#if !SDK_V10
@_spi(Private) import SentryTestUtils
#if SWIFT_PACKAGE
@_spi(Private) @testable import SentryCrashV9Swift
#if !SDK_V10
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
#else
@_spi(Private) @testable import Sentry
#endif
import _SentryPrivate
import XCTest

class SentryCrashIntegrationTests: NotificationCenterTestCase {

    private static let dsnAsString = TestConstants.dsnAsString(username: "SentryCrashIntegrationTests")

    private class Fixture {
        let dateProvider = TestCurrentDateProvider()
        let dispatchQueueWrapper = TestSentryDispatchQueueWrapper()
        let hub: SentryHubInternal
        let client: TestClient!
        let options: Options
        let sentryCrash: TestSentryCrashWrapper
        let fileManager: TestFileManager

        init() throws {
            SentryDependencyContainer.sharedInstance().sysctlWrapper = TestSysctl()
            sentryCrash = TestSentryCrashWrapper(processInfoWrapper: ProcessInfo.processInfo)
            sentryCrash.internalActiveDurationSinceLastCrash = 5.0
            sentryCrash.internalCrashedLastLaunch = true

            options = Options()
            options.dsn = SentryCrashIntegrationTests.dsnAsString
            options.releaseName = TestData.appState.releaseName
            options.tracesSampleRate = 1.0

            client = TestClient(options: options, fileManager: try SentryFileManager(
                options: options,
                dateProvider: dateProvider,
                dispatchQueueWrapper: dispatchQueueWrapper
            ))
            hub = TestHub(client: client, andScope: nil)

            fileManager = try TestFileManager(
                options: options,
                dateProvider: dateProvider,
                dispatchQueueWrapper: dispatchQueueWrapper
            )

            SentryDependencyContainer.sharedInstance().dateProvider = dateProvider
        }

        var session: SentrySession {
            let session = SentrySession(releaseName: "1.0.0", distinctId: "some-id")
            session.incrementErrors()

            return session
        }

        func getSut() throws -> SentryCrashIntegration<MockCrashDependencies> {
            return try getSut(crashWrapper: sentryCrash)
        }

        func getSut(crashWrapper: SentryCrashReporter, fileManager: SentryFileManager? = nil, options: Options? = nil) throws -> SentryCrashIntegration<MockCrashDependencies> {
            let mockedDependencies = MockCrashDependencies(crashWrapper: crashWrapper, dispatchQueueWrapper: dispatchQueueWrapper, fileManager: fileManager)
            return try XCTUnwrap(SentryCrashIntegration(with: options ?? self.options, dependencies: mockedDependencies))
        }

        var sutWithoutCrash: SentryCrashIntegration<MockCrashDependencies>? {
            let crash = sentryCrash
            crash.internalCrashedLastLaunch = false
            let mockedDependencies = MockCrashDependencies(crashWrapper: crash, dispatchQueueWrapper: dispatchQueueWrapper)
            return SentryCrashIntegration(with: options, dependencies: mockedDependencies)
        }
    }

    private var fixture: Fixture!

    override func setUpWithError() throws {
        try super.setUpWithError()
        fixture = try Fixture()

        fixture.client.fileManager.deleteCurrentSession()
        fixture.client.fileManager.deleteCrashedSession()
        fixture.client.fileManager.deleteAppState()
        fixture.client.fileManager.deleteAppState()
        fixture.client.fileManager.deleteAppHangEvent()

        SentrySDK.setStart(with: fixture.options)
    }

    override func tearDown() {
        super.tearDown()
        fixture.client.fileManager.deleteCurrentSession()
        fixture.client.fileManager.deleteCrashedSession()
        fixture.client.fileManager.deleteAbnormalSession()
        fixture.client.fileManager.deleteAppState()
        fixture.client.fileManager.deleteAppHangEvent()

        // swiftlint:disable:next avoid_clear_test_state - just disabled to allow adding the SwiftLint rule. Please double check if you can remove this when touching this.
        clearTestState()
    }

    override class func tearDown() {
        SentryDependencyContainer.sharedInstance().crashReporter.uninstall()
        super.tearDown()
    }

    func testNSExceptionMonitor_whenDisablingWithDebugLogging_shouldNotUseSDKLogOutput() throws {
        // -- Arrange --
        let api = try XCTUnwrap(sentrycrashcm_nsexception_getAPI())
        let setEnabled = try XCTUnwrap(api.pointee.setEnabled)
        let isEnabled = try XCTUnwrap(api.pointee.isEnabled)
        let wasEnabled = isEnabled()
        let oldDebug = SentrySDKLog.isDebug
        let oldLevel = SentrySDKLog.diagnosticLevel
        let oldOutput = SentrySDKLog.getLogOutput()
        defer {
            SentrySDKLog.setOutput(oldOutput)
            SentrySDKLogSupport.configure(oldDebug, diagnosticLevel: oldLevel)
            setEnabled(wasEnabled)
        }

        setEnabled(true)
        SentrySDKLogSupport.configure(true, diagnosticLevel: .debug)
        let logOutput = TestLogOutput()
        let shutdownThread = Thread.current
        SentrySDKLog.setOutput { message in
            // SDK initialization can still be logging on background threads.
            if Thread.current === shutdownThread {
                logOutput.log(message)
            }
        }

        // -- Act --
        setEnabled(false)

        // -- Assert --
        XCTAssertFalse(isEnabled())
        XCTAssertEqual(logOutput.loggedMessages.count, 0,
                       "Disabling the NSException monitor must use async-safe logging because other threads can hold stdout's lock. SDK logs: \(logOutput.loggedMessages)")
    }

    // Test for GH-581
    func testReleaseNamePassedToSentryCrash() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        let releaseName = "1.0.0"
        let dist = "14G60"
        // The start of the SDK installs all integrations
        SentrySDK.start { options in
            options.dsn = SentryCrashIntegrationTests.dsnAsString
            options.releaseName = releaseName
            options.dist = dist
            options.removeAllIntegrations()
            options.enableCrashHandler = true
        }

        // To test this properly we need SentryCrash and SentryCrashIntegration installed and registered on the current hub of the SDK.

        let userInfo = try XCTUnwrap(SentryDependencyContainer.sharedInstance().crashReporter.userInfo)
        assertUserInfoField(userInfo: userInfo, key: "release", expected: releaseName)
        assertUserInfoField(userInfo: userInfo, key: "dist", expected: dist)
    }

    func testConfigureScope_whenEnvironmentSetInOptions_shouldPassEnvironmentToSentryCrash() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        let environment = "production"
        SentrySDK.start { options in
            options.dsn = SentryCrashIntegrationTests.dsnAsString
            options.environment = environment
            options.removeAllIntegrations()
            options.enableCrashHandler = true
        }

        let userInfo = try XCTUnwrap(SentryDependencyContainer.sharedInstance().crashReporter.userInfo)
        assertUserInfoField(userInfo: userInfo, key: "environment", expected: environment)
    }

    func testConfigureScope_shouldPassRunIdToSentryCrash() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        // -- Arrange --
        SentryDependencyContainer.sharedInstance().currentRun = SentryCurrentRun(id: SentryCurrentRun.ID(rawValue: "current-run-id"))

        // -- Act --
        SentrySDK.start { options in
            options.dsn = SentryCrashIntegrationTests.dsnAsString
            options.removeAllIntegrations()
            options.enableCrashHandler = true
        }

        // -- Assert --
        let userInfo = try XCTUnwrap(SentryDependencyContainer.sharedInstance().crashReporter.userInfo)
        assertUserInfoField(userInfo: userInfo, key: SentryCurrentRun.userInfoKey, expected: "current-run-id")
    }

    func testContext_IsPassedToSentryCrash() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        SentrySDK.start { options in
            options.dsn = SentryCrashIntegrationTests.dsnAsString
            options.removeAllIntegrations()
            options.enableCrashHandler = true
        }

        let userInfo = try XCTUnwrap(SentryDependencyContainer.sharedInstance().crashReporter.userInfo)
        let context = userInfo["context"] as? [String: Any]

        assertContext(context: context)
    }

    func testEnableMemoryIntrospection_whenTrue_shouldSetIntrospectMemoryOnCrashReporter() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        // Arrange
        fixture.options.enableMemoryIntrospection = true

        // Act
        _ = try fixture.getSut()

        // Assert
        XCTAssertTrue(SentryDependencyContainer.sharedInstance().crashReporter.introspectMemory)
    }

    func testEnableMemoryIntrospection_whenFalse_shouldSetIntrospectMemoryOnCrashReporter() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        // Arrange
        fixture.options.enableMemoryIntrospection = false

        // Act
        _ = try fixture.getSut()

        // Assert
        XCTAssertFalse(SentryDependencyContainer.sharedInstance().crashReporter.introspectMemory)
    }

    func testEnableMemoryIntrospection_defaultValue_shouldBeFalse() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        // Arrange - use default options value

        // Act
        _ = try fixture.getSut()

        // Assert - should be false by default
        XCTAssertFalse(SentryDependencyContainer.sharedInstance().crashReporter.introspectMemory)
    }

    func testEndSessionAsCrashed_WithCurrentSession() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        let expectedCrashedSession = givenCrashedSession()
        SentrySDKInternal.setCurrentHub(fixture.hub)

        try advanceTime(bySeconds: 10)

        _ = try fixture.getSut()

        assertCrashedSessionStored(expected: expectedCrashedSession)
    }

#if !SDK_V10
    func testProductionInstaller_whenWrapperOverridden_shouldFinalizeSessionWithOverride() throws {
        // -- Arrange --
        let container = SentryDependencyContainer.sharedInstance()
        let defaultWrapper = container.crashWrapper
        let override = fixture.sentryCrash
        container.crashWrapper = override
        container.fileManager = fixture.client.fileManager
        let expectedSession = givenCrashedSession()
        SentrySDKInternal.setCurrentHub(fixture.hub)
        try advanceTime(bySeconds: 10)

        // -- Act --
        // Exercise the registered production provider, not MockCrashDependencies.
        let integration = try XCTUnwrap(SentryCrashV9Backend.installIntegration(
            options: fixture.options,
            dependencies: container
        ))
        defer { integration.uninstall() }

        // -- Assert --
        XCTAssertFalse(defaultWrapper === override)
        XCTAssertIdentical(container.crashWrapper, override)
        assertCrashedSessionStored(expected: expectedSession)
    }

    func testProductionInstaller_whenWrapperOverridden_shouldUseOverrideInReportSink() throws {
        // -- Arrange --
        let container = SentryDependencyContainer.sharedInstance()
        fixture.sentryCrash.internalCrashedLastLaunch = false
        fixture.sentryCrash.internalDurationFromCrashStateInitToLastCrash = 0.001
        container.crashWrapper = fixture.sentryCrash
        container.dispatchQueueWrapper = fixture.dispatchQueueWrapper
        SentrySDKInternal.setCurrentHub(fixture.hub)
        XCTAssertFalse(SentrySDK.detectedStartUpCrash)
        let integration = try XCTUnwrap(SentryCrashV9Backend.installIntegration(
            options: fixture.options,
            dependencies: container
        ))
        defer {
            sentrycrash_deleteAllReports()
            integration.uninstall()
        }
        // A minimal stored report is enough to reach the installed sink. Conversion/capture
        // is not under test; the wrapper's duration must trigger startup-crash handling.
        let reportId = "{}".withCString { sentrycrash_addUserReport($0, 2) }
        XCTAssertGreaterThan(reportId, 0)
        let completed = expectation(description: "Production report sink completed")

        // -- Act --
        container.crashReporter.sendAllReports { _, _, _ in completed.fulfill() }
        wait(for: [completed], timeout: 5)

        // -- Assert --
        XCTAssertTrue(SentrySDK.detectedStartUpCrash)
    }
#endif // !SDK_V10

    func testEndSessionAsCrashed_WithPendingUnhandledCurrentSession_EndsSessionAsCrashed() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        // -- Arrange --
        _ = givenPendingUnhandledCurrentSession()
        SentrySDKInternal.setCurrentHub(fixture.hub)

        try advanceTime(bySeconds: 10)

        // -- Act --
        _ = try fixture.getSut()

        // -- Assert --
        let crashedSession = try XCTUnwrap(fixture.client.fileManager.readCrashedSession())
        XCTAssertEqual(SentrySessionStatus.crashed, crashedSession.status)
        XCTAssertNil(fixture.client.fileManager.readCurrentSession())
    }

    #if os(iOS) || os(tvOS)
    func testEndSessionAsCrashed_WhenOOM_WithCurrentSession() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        givenOOMAppState()
        SentrySDKInternal.startInvocations = 1

        let expectedCrashedSession = givenCrashedSession()

        SentrySDKInternal.setCurrentHub(fixture.hub)
        try advanceTime(bySeconds: 10)

        _ = try XCTUnwrap(fixture.sutWithoutCrash)

        assertCrashedSessionStored(expected: expectedCrashedSession)
    }

    func testOutOfMemoryTrackingDisabled() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        givenOOMAppState()

        let session = givenCurrentSession()

        _ = try XCTUnwrap(fixture.sutWithoutCrash)

        let options = fixture.options
        options.enableWatchdogTerminationTracking = false

        let fileManager = fixture.client.fileManager
        try XCTAssertTrue(session.isEqual(to: XCTUnwrap(fileManager.readCurrentSession())))
        XCTAssertNil(fileManager.readCrashedSession())
        XCTAssertNil(fileManager.readAbnormalSession())
    }

    #endif

    func testEndSessionAsCrashed_NoClientSet() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        let (_, _) = try givenSutWithGlobalHub()

        let fileManager = fixture.client.fileManager
        XCTAssertNil(fileManager.readCurrentSession())
        XCTAssertNil(fileManager.readCrashedSession())
        XCTAssertNil(fileManager.readAbnormalSession())
    }

    func testEndSessionAsCrashed_NoCrashLastLaunch() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        let session = givenCurrentSession()

        let sentryCrash = fixture.sentryCrash
        sentryCrash.internalCrashedLastLaunch = false
        _ = try fixture.getSut(crashWrapper: sentryCrash)

        let fileManager = fixture.client.fileManager
        try XCTAssertTrue(session.isEqual(to: XCTUnwrap(fileManager.readCurrentSession())))
        XCTAssertNil(fileManager.readCrashedSession())
        XCTAssertNil(fileManager.readAbnormalSession())
    }

    func testEndSessionAsCrashed_NoCurrentSession() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        let (_, _) = try givenSutWithGlobalHub()

        let fileManager = fixture.client.fileManager
        XCTAssertNil(fileManager.readCurrentSession())
        XCTAssertNil(fileManager.readCrashedSession())
        XCTAssertNil(fileManager.readAbnormalSession())
    }

    // Abnormal sessions only work when we the SDK can detect fatal app hang events. These only work on iOS, tvOS and macCatalyst
#if os(iOS) || os(tvOS)

    func testEndSessionAsAbnormal_NoHubBound() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        // Arrange
        let sentryCrash = fixture.sentryCrash
        sentryCrash.internalCrashedLastLaunch = false

        // Act
        _ = try fixture.getSut(crashWrapper: sentryCrash)

        // Assert
        let fileManager = fixture.client.fileManager
        XCTAssertNil(fileManager.readCurrentSession())
        XCTAssertNil(fileManager.readCrashedSession())
        XCTAssertNil(fileManager.readAbnormalSession())
    }

    func testEndSessionAsAbnormal_NoCurrentSession() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        // Arrange
        SentrySDKInternal.setCurrentHub(fixture.hub)
        let sentryCrash = fixture.sentryCrash
        sentryCrash.internalCrashedLastLaunch = false

        // Act
        _ = try fixture.getSut(crashWrapper: sentryCrash)

        // Assert
        let fileManager = fixture.client.fileManager
        XCTAssertNil(fileManager.readCurrentSession())
        XCTAssertNil(fileManager.readCrashedSession())
        XCTAssertNil(fileManager.readAbnormalSession())
    }

    func testEndSessionAsAbnormal_NoAppHangEvent() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        // Arrange
        SentrySDKInternal.setCurrentHub(fixture.hub)
        let sentryCrash = fixture.sentryCrash
        sentryCrash.internalCrashedLastLaunch = false

        let session = givenCurrentSession()

        // Act
        _ = try fixture.getSut(crashWrapper: sentryCrash)

        // Assert
        let fileManager = fixture.client.fileManager
        try XCTAssertTrue(session.isEqual(to: XCTUnwrap(fileManager.readCurrentSession())))
        XCTAssertNil(fileManager.readCrashedSession())
        XCTAssertNil(fileManager.readAbnormalSession())
    }

    func testEndSessionAsAbnormal_AppHangEventDeletedInBetween() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        // Arrange
        let fileManager = try DeleteAppHangWhenCheckingExistenceFileManager(
            options: fixture.options,
            dateProvider: TestCurrentDateProvider(),
            dispatchQueueWrapper: fixture.dispatchQueueWrapper
        )
        fixture.client.fileManager = fileManager

        SentrySDKInternal.setCurrentHub(fixture.hub)
        let sentryCrash = fixture.sentryCrash
        sentryCrash.internalCrashedLastLaunch = false

        let session = givenCurrentSession()
        let appHangEvent = Event()
        fileManager.storeAppHang(appHangEvent)

        // Act
        _ = try fixture.getSut(crashWrapper: sentryCrash, fileManager: fileManager)

        // Assert
        try XCTAssertTrue(session.isEqual(to: XCTUnwrap(fileManager.readCurrentSession())))
        XCTAssertNil(fileManager.readCrashedSession())
        XCTAssertNil(fileManager.readAbnormalSession())
    }

    func testEndSessionAsAbnormal_AppHangEvent_EndsSessionAsAbnormal() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        // Arrange
        SentrySDKInternal.setCurrentHub(fixture.hub)
        let sentryCrash = fixture.sentryCrash
        sentryCrash.internalCrashedLastLaunch = false

        let session = givenCurrentSession()

        let fileManager = fixture.client.fileManager
        let appHangEvent = Event()
        fileManager.storeAppHang(appHangEvent)

        // Act
        _ = try fixture.getSut(crashWrapper: sentryCrash)

        // Assert
        XCTAssertNil(fileManager.readCurrentSession())
        XCTAssertNil(fileManager.readCrashedSession())

        let actualSession = try XCTUnwrap(fileManager.readAbnormalSession())

        XCTAssertEqual(SentrySessionStatus.abnormal, actualSession.status)
        XCTAssertEqual(session.started.timeIntervalSince1970, actualSession.started.timeIntervalSince1970, accuracy: 0.001)

        let appHangEventTimestamp = try XCTUnwrap(appHangEvent.timestamp)
        let sessionEndTimestamp = try XCTUnwrap(actualSession.timestamp)
        XCTAssertEqual(appHangEventTimestamp.timeIntervalSince1970, sessionEndTimestamp.timeIntervalSince1970, accuracy: 0.001)
    }

    func testEndSessionAsAbnormal_AppHangEventWithPendingUnhandledSession_EndsSessionAsAbnormal() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        // -- Arrange --
        SentrySDKInternal.setCurrentHub(fixture.hub)
        let sentryCrash = fixture.sentryCrash
        sentryCrash.internalCrashedLastLaunch = false

        _ = givenPendingUnhandledCurrentSession()

        let fileManager = fixture.client.fileManager
        fileManager.storeAppHang(Event())

        // -- Act --
        _ = try fixture.getSut(crashWrapper: sentryCrash)

        // -- Assert --
        let actualSession = try XCTUnwrap(fileManager.readAbnormalSession())
        XCTAssertEqual(SentrySessionStatus.abnormal, actualSession.status)
        XCTAssertNil(fileManager.readCurrentSession())
        XCTAssertNil(fileManager.readCrashedSession())
    }

    func testEndSessionAsAbnormal_AppHangEventAndCrash_EndsSessionAsCrashed() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        // Arrange
        let expectedCrashedSession = givenCrashedSession()
        SentrySDKInternal.setCurrentHub(fixture.hub)
        let fileManager = fixture.client.fileManager
        let appHangEvent = Event()
        fileManager.storeAppHang(appHangEvent)

        try advanceTime(bySeconds: 10)

        // Act
        _ = try fixture.getSut()

        // Assert
        assertCrashedSessionStored(expected: expectedCrashedSession)
        XCTAssertNil(fileManager.readAbnormalSession())
    }

#endif // os(iOS) || os(tvOS)

    func testUninstall_DoesNotUpdateLocale_OnLocaleDidChangeNotification() throws {
#if SDK_V10
        throw XCTSkip("Locale is not set on device context in SDK v10")
#else
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        let (sut, hub) = try givenSutWithGlobalHubAndCrashWrapper()

        let locale = "garbage"
        setLocaleToGlobalScope(locale: locale)

        sut.uninstall()

        localeDidChange()

        assertLocaleOnHub(locale: locale, hub: hub)
#endif
    }

    func testOSCorrectlySetToScopeContext() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        let (_, hub) = try givenSutWithGlobalHubAndCrashWrapper()

        assertContext(context: hub.scope.contextDictionary as? [String: Any] ?? ["": ""])
    }

    func testLocaleChanged_NoDeviceContext_SetsCurrentLocale() throws {
#if SDK_V10
        throw XCTSkip("Locale is not set on device context in SDK v10")
#else
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        let (sut, hub) = try givenSutWithGlobalHub()
        defer {
            sut.uninstall()
        }

        SentrySDK.configureScope { scope in
            scope.removeContext(key: "device")
        }

        localeDidChange()

        assertLocaleOnHub(locale: Locale.autoupdatingCurrent.identifier, hub: hub)
        #endif
    }

    func testLocaleChanged_DifferentLocale_SetsCurrentLocale() throws {
#if SDK_V10
        throw XCTSkip("Locale is not set on device context in SDK v10")
#else
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        let (sut, hub) = try givenSutWithGlobalHubAndCrashWrapper()
        defer {
            sut.uninstall()
        }

        setLocaleToGlobalScope(locale: "garbage")

        localeDidChange()

        assertLocaleOnHub(locale: Locale.autoupdatingCurrent.identifier, hub: hub)
#endif // !SDK_V10
    }

    func testLocaleChanged_whenV10_shouldNotSetDeviceLocale() throws {
#if !SDK_V10
        throw XCTSkip("Locale is not set on device context in SDK v10")
#else
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        // -- Arrange --
        let (sut, hub) = try givenSutWithGlobalHubAndCrashWrapper()
        defer {
            sut.uninstall()
        }

        // -- Act --
        localeDidChange()

        // -- Assert --
        let context = hub.scope.contextDictionary as? [String: Any] ?? ["": ""]
        let device = context["device"] as? [String: Any]
        XCTAssertNil(device?["locale"])
#endif // !SDK_V10
    }

    func testStartUpCrash_CallsFlush() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        let (sut, hub) = try givenSutWithGlobalHubAndCrashWrapper()

        // Manually reset and enable the crash state because tearing down the global state in SentryCrash to achieve the same is complicated and doesn't really work.
        let crashStatePath = String(cString: sentrycrashstate_filePath())
        let api = sentrycrashcm_appstate_getAPI()
        sentrycrashstate_initialize(crashStatePath)
        api?.pointee.setEnabled(true)

        let transport = TestTransport()
        let client = SentryClientInternal(options: fixture.options, fileManager: fixture.fileManager)
        Dynamic(client).transportAdapter = TestTransportAdapter(transports: [transport], options: fixture.options)
        hub.bindClient(client)

        delayNonBlocking(timeout: 0.01)

        // Manually simulate a crash
        sentrycrashstate_notifyAppCrash()

        try givenStoredSentryCrashReport(resource: "Fixtures/crash-report-1")

        // Force reloading of crash state
        sentrycrashstate_initialize(sentrycrashstate_filePath())
        // Force sending all reports, because the crash reports are only sent once after first init.
        sut.sendAllSentryCrashReports()

        XCTAssertEqual(1, transport.flushInvocations.count)
        XCTAssertEqual(5.0, transport.flushInvocations.first)

        // Reset and disable crash state
        sentrycrashstate_reset()
        api?.pointee.setEnabled(false)
    }

#if os(macOS) && !SENTRY_NO_UI_FRAMEWORK

    func testUncaughtExceptions_Enabled() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        // -- Arrange --
        let options = Options()
        options.enableUncaughtNSExceptionReporting = true
        options.enableSwizzling = true
        options.enableCrashHandler = true

        // -- Act & Assert --
        try assertUncaughtExceptionConfiguration(options: options, expectedCallCount: 1)
    }

    func testUncaughtExceptions_Enabled_ButSwizzlingDisabled() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        // -- Arrange --
        let options = Options()
        options.enableUncaughtNSExceptionReporting = true
        options.enableSwizzling = false
        options.enableCrashHandler = true

        // -- Act & Assert --
        try assertUncaughtExceptionConfiguration(options: options, expectedCallCount: 0)
    }

    func testUncaughtExceptions_Disabled() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        // -- Arrange --
        let options = Options()
        options.enableUncaughtNSExceptionReporting = false
        options.enableSwizzling = true
        options.enableCrashHandler = true

        // -- Act & Assert --
        try assertUncaughtExceptionConfiguration(options: options, expectedCallCount: 0)
    }

    private func assertUncaughtExceptionConfiguration(options: Options, expectedCallCount: Int) throws {
        // These integration tests verify option gating. Real defaults registration and AppKit
        // swizzles are covered by SentryUncaughtNSExceptionsTests and outlive an SDK instance:
        // resetUserDefaults cannot undo registration defaults or once-only swizzles.
        let selectors = [
            #selector(SentryUncaughtNSExceptions.configureCrashOnExceptions),
            #selector(SentryUncaughtNSExceptions.swizzleNSApplicationReportException),
            #selector(SentryUncaughtNSExceptions.swizzleNSApplicationCrashOnException)
        ]
        var calls: [Selector] = []
        var replacements: [(method: Method, original: IMP, replacement: IMP)] = []
        defer {
            for replacement in replacements.reversed() {
                method_setImplementation(replacement.method, replacement.original)
                imp_removeBlock(replacement.replacement)
            }
        }
        for selector in selectors {
            let method = try XCTUnwrap(class_getClassMethod(SentryUncaughtNSExceptions.self, selector))
            let block: @convention(block) (AnyObject) -> Void = { _ in calls.append(selector) }
            let replacement = imp_implementationWithBlock(block)
            let original = method_setImplementation(method, replacement)
            replacements.append((method, original, replacement))
        }

        _ = try givenSutWithGlobalHubAndCrashWrapper(options)

        for selector in selectors {
            XCTAssertEqual(calls.filter { $0 == selector }.count, expectedCallCount, NSStringFromSelector(selector))
        }
    }
#endif // os(macOS) && !SENTRY_NO_UI_FRAMEWORK

    func testEnableCppExceptionsV2_SwapsCxaThrow() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        // Arrange
        defer { sentrycrashct_unswap_cxa_throw() }

        let options = Options()
        options.experimental.enableUnhandledCPPExceptionsV2 = true
        options.enableCrashHandler = true

        let (_, _) = try givenSutWithGlobalHubAndCrashWrapper(options)

        // Assert
        XCTAssertTrue(sentrycrashct_is_cxa_throw_swapped(), "C++ exception throw handler must be swapped when enableUnhandledCPPExceptionsV2 is true.")
    }

    func testCppExceptionsV2NotEnabled_DoesNotSwapCxaThrow() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        // Arrange
        defer { sentrycrashct_unswap_cxa_throw() }

        let options = Options()
        options.experimental.enableUnhandledCPPExceptionsV2 = false
        options.enableCrashHandler = true

        // Act
        let (_, _) = try givenSutWithGlobalHubAndCrashWrapper(options)

        // Assert
        XCTAssertFalse(sentrycrashct_is_cxa_throw_swapped(), "C++ exception throw handler must NOT be swapped when enableUnhandledCPPExceptionsV2 is false.")
    }

    func testEnableTracingForCrashes_SetsCallback() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        let options = Options()
        options.enablePersistingTracesWhenCrashing = true
        options.enableCrashHandler = true

        let (_, _) = try givenSutWithGlobalHubAndCrashWrapper(options)

        XCTAssertTrue(sentrycrash_hasSaveTransaction())
    }

    func testEnableTracingForCrashes_Uninstall_RemovesCallback() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        let options = Options()
        options.enablePersistingTracesWhenCrashing = true
        options.enableCrashHandler = true

        let (sut, _) = try givenSutWithGlobalHubAndCrashWrapper(options)

        sut.uninstall()

        XCTAssertFalse(sentrycrash_hasSaveTransaction())
    }

    func testEnableTracingForCrashes_Disabled_DoesNotSetCallback() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        let options = Options()
        options.enablePersistingTracesWhenCrashing = false
        options.enableCrashHandler = true

        let (_, _) = try givenSutWithGlobalHubAndCrashWrapper(options)

        XCTAssertFalse(sentrycrash_hasSaveTransaction())
    }

    func testEnableTracingForCrashes_InvokeCallback_StoresTransaction() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        let options = fixture.options
        options.enablePersistingTracesWhenCrashing = true

        let client = SentryClientInternal(options: options)
        defer { client?.fileManager.deleteAllEnvelopes() }
        let hub = SentryHubInternal(client: client, andScope: nil)
        SentrySDKInternal.setCurrentHub(hub)

        _ = try fixture.getSut(crashWrapper: SentryDependencyContainer.sharedInstance().crashWrapper)

        let transaction = SentrySDK.startTransaction(name: "Crashing", operation: "Operation", bindToScope: true)

        sentrycrash_invokeSaveTransaction()

        XCTAssertTrue(transaction.isFinished)

        XCTAssertEqual(1, client?.fileManager.getAllEnvelopes().count)
        let transactionEnvelopeFileContents = try XCTUnwrap(client?.fileManager.getOldestEnvelope())
        let envelope = try XCTUnwrap(SentrySerializationSwift.envelope(with: transactionEnvelopeFileContents.contents))
        XCTAssertEqual(1, envelope.items.count)
        XCTAssertEqual("transaction", envelope.items.first?.header.type)
    }

    #if SWIFT_PACKAGE
    // Suppress the intentional deprecated API use in this compatibility regression test.
    @available(*, deprecated)
    func testLegacyCrashCallback_whenCalled_shouldStoreTransaction() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        // -- Arrange --
        let options = fixture.options
        options.enablePersistingTracesWhenCrashing = true
        let client = try XCTUnwrap(SentryClientInternal(options: options))
        defer { client.fileManager.deleteAllEnvelopes() }
        SentrySDKInternal.setCurrentHub(SentryHubInternal(client: client, andScope: nil))
        _ = try fixture.getSut(crashWrapper: SentryDependencyContainer.sharedInstance().crashWrapper)
        let transaction = SentrySDK.startTransaction(name: "Crashing", operation: "Operation", bindToScope: true)

        // -- Act --
        SentryCrashV9Swift.sentry_finishAndSaveTransaction()

        // -- Assert --
        XCTAssertTrue(transaction.isFinished)
        XCTAssertEqual(1, client.fileManager.getAllEnvelopes().count)
        let contents = try XCTUnwrap(client.fileManager.getOldestEnvelope())
        let envelope = try XCTUnwrap(SentrySerializationSwift.envelope(with: contents.contents))
        XCTAssertEqual(1, envelope.items.count)
        XCTAssertEqual("transaction", envelope.items.first?.header.type)
    }
    #endif

    func testEnableTracingForCrashes_InvokeCallbackWhenNoSpanOnScope_TransactionNotFinished() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        let options = fixture.options
        options.enablePersistingTracesWhenCrashing = true

        let client = SentryClientInternal(options: options)
        defer { client?.fileManager.deleteAllEnvelopes() }
        let hub = SentryHubInternal(client: client, andScope: nil)
        SentrySDKInternal.setCurrentHub(hub)

        _ = try fixture.getSut(crashWrapper: SentryDependencyContainer.sharedInstance().crashWrapper)

        let transaction = SentrySDK.startTransaction(name: "name", operation: "operation", bindToScope: true)
        SentrySDKInternal.currentHub().scope.span = nil

        sentrycrash_invokeSaveTransaction()

        XCTAssertFalse(transaction.isFinished)
        XCTAssertEqual(0, client?.fileManager.getAllEnvelopes().count)
    }

    func testEnableTracingForCrashes_InvokeCallback_WhenSpanOnScopeIsNotATracer_StoresTransaction() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        let options = fixture.options
        options.enablePersistingTracesWhenCrashing = true

        let client = SentryClientInternal(options: options)
        defer { client?.fileManager.deleteAllEnvelopes() }
        let hub = SentryHubInternal(client: client, andScope: nil)
        SentrySDKInternal.setCurrentHub(hub)

        _ = try fixture.getSut(crashWrapper: SentryDependencyContainer.sharedInstance().crashWrapper)

        let transaction = SentrySDK.startTransaction(name: "name", operation: "operation", bindToScope: true)
        let span = transaction.startChild(operation: "child")
        SentrySDKInternal.currentHub().scope.span = span

        sentrycrash_invokeSaveTransaction()

        XCTAssertEqual(1, client?.fileManager.getAllEnvelopes().count)
        let transactionEnvelopeFileContents = try XCTUnwrap(client?.fileManager.getOldestEnvelope())
        let envelope = try XCTUnwrap(SentrySerializationSwift.envelope(with: transactionEnvelopeFileContents.contents))
        XCTAssertEqual(1, envelope.items.count)
        XCTAssertEqual("transaction", envelope.items.first?.header.type)
    }

    func testAttributesAreNotPassedToSentryCrash() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        // Start the SDK without any integration
        SentrySDK.start { options in
            options.dsn = SentryCrashIntegrationTests.dsnAsString
            options.removeAllIntegrations()
        }

        // Configure some attributes
        SentrySDK.configureScope { scope in
            scope.setAttribute(value: "value", key: "key")
            scope.setEnvironment("test-attributes")
        }

        // UserInfo is set when installing the integration, so let's manually install it again to use the new scope values
        _ = try fixture.getSut()

        let userInfo = try XCTUnwrap(SentryDependencyContainer.sharedInstance().crashReporter.userInfo)
        // Double check the environment just set is in the user info
        assertUserInfoField(userInfo: userInfo, key: "environment", expected: "test-attributes")
        // Validate there is no attributes in the user info
        XCTAssertNil(userInfo["attributes"])
    }

    // MARK: - lastRunStatus

    func testInit_setsCrashReporterInstalled() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        // -- Arrange --
        XCTAssertFalse(SentrySDKInternal.crashReporterInstalled)

        // -- Act --
        _ = try fixture.getSut()

        // -- Assert --
        XCTAssertTrue(SentrySDKInternal.crashReporterInstalled)
    }

    func testInit_whenNoCrash_shouldNotCallOnLastRunStatusCallback() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        // -- Arrange --
        // The .didNotCrash callback is now deferred to after all integrations
        // install (in SentrySwiftIntegrationInstaller), so the crash integration
        // itself should never call it.
        var callbackCalled = false

        fixture.options.onLastRunStatusDetermined = { _, _ in
            callbackCalled = true
        }

        let crash = fixture.sentryCrash
        crash.internalCrashedLastLaunch = false

        // -- Act --
        _ = try fixture.getSut(crashWrapper: crash)

        // -- Assert --
        XCTAssertFalse(callbackCalled)
        XCTAssertFalse(SentrySDKInternal.lastRunStatusCalled)
    }

    func testInit_whenCrash_shouldNotCallOnLastRunStatusCallback() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        // -- Arrange --
        var callbackCalled = false

        fixture.options.onLastRunStatusDetermined = { _, _ in
            callbackCalled = true
        }

        let crash = fixture.sentryCrash
        crash.internalCrashedLastLaunch = true
        SentryDependencyContainer.sharedInstance().crashWrapper = crash

        // -- Act --
        _ = try fixture.getSut(crashWrapper: crash)

        // -- Assert --
        // The callback should NOT be called during integration init when there
        // was a crash. It will be called later from SentryClient when processing
        // the crash event.
        XCTAssertFalse(callbackCalled)
        XCTAssertFalse(SentrySDKInternal.lastRunStatusCalled)
    }

    func testInit_whenNoCrashAndNoCallback_shouldNotCrash() throws {
        try XCTSkipIf(SentryTestSetup.isKSCrashEnabled, "Skipping SentryCrash test while in KSCrash mode")

        // -- Arrange --
        fixture.options.onLastRunStatusDetermined = nil
        let crash = fixture.sentryCrash
        crash.internalCrashedLastLaunch = false

        // -- Act & Assert -- (should not crash)
        _ = try fixture.getSut(crashWrapper: crash)
    }

    private func givenCurrentSession() -> SentrySession {
        // serialize sets the timestamp
        let session = SentrySession(jsonObject: fixture.session.serialize())!
        fixture.client.fileManager.storeCurrentSession(session)
        return session
    }

    private func givenPendingUnhandledCurrentSession() -> SentrySession {
        // serialize sets the timestamp
        let session = SentrySession(jsonObject: fixture.session.serialize())!
        session.markPendingUnhandled()
        fixture.client.fileManager.storeCurrentSession(session)
        return session
    }

    private func givenCrashedSession() -> SentrySession {
        let session = givenCurrentSession()
        session.endCrashed(withTimestamp: SentryDependencyContainer.sharedInstance().dateProvider.date().addingTimeInterval(5))

        return session
    }

    #if os(iOS) || os(tvOS)
    private func givenOOMAppState() {
        let appState = SentryAppState(releaseName: TestData.appState.releaseName, osVersion: UIDevice.current.systemVersion, vendorId: UIDevice.current.identifierForVendor?.uuidString ?? "", isDebugging: false, systemBootTimestamp: SentryDependencyContainer.sharedInstance().dateProvider.date())
        appState.isActive = true
        fixture.client.fileManager.store(appState)
        fixture.client.fileManager.moveAppStateToPreviousAppState()
    }
    #endif

    private func givenSutWithGlobalHub() throws -> (SentryCrashIntegration<MockCrashDependencies>, SentryHubInternal) {
        let sut = try XCTUnwrap(fixture.getSut())
        let hub = fixture.hub
        SentrySDKInternal.setCurrentHub(hub)

        return (sut, hub)
    }

    private func givenSutWithGlobalHubAndCrashWrapper(_ options: Options? = nil) throws -> (SentryCrashIntegration<MockCrashDependencies>, SentryHubInternal) {
#if os(iOS) || os(tvOS)
        SentryDependencyContainer.sharedInstance().uiDeviceWrapper.start()
#endif
        let sut = try fixture.getSut(crashWrapper: SentryDependencyContainer.sharedInstance().crashWrapper, options: options)
        let hub = fixture.hub
        SentrySDKInternal.setCurrentHub(hub)

        return (sut, hub)
    }

#if !SDK_V10
    private func setLocaleToGlobalScope(locale: String) {
        SentrySDK.configureScope { scope in
            guard var device = scope.contextDictionary["device"] as? [String: Any] else {
                XCTFail("No device found on context.")
                return
            }

            device["locale"] = locale
            scope.setContext(value: device, key: "device")
        }
    }
#endif

    private func assertUserInfoField(userInfo: [AnyHashable: Any], key: String, expected: String) {
        if let actual = userInfo[key] as? String {
            XCTAssertEqual(expected, actual)
        } else {
            XCTFail("\(key) not passed to SentryCrash.userInfo")
        }
    }

    private func assertCrashedSessionStored(expected: SentrySession) {
        let crashedSession = fixture.client.fileManager.readCrashedSession()
        XCTAssertEqual(SentrySessionStatus.crashed, crashedSession?.status)
        try XCTAssertTrue(expected.isEqual(to: XCTUnwrap(crashedSession)))
        XCTAssertNil(fixture.client.fileManager.readCurrentSession())
    }

    private func assertContext(context: [String: Any]?) {
        guard let os = context?["os"] as? [String: Any] else {
            XCTFail("No OS found on context.")
            return
        }

        guard let device = context?["device"] as? [String: Any] else {
            XCTFail("No device found on context.")
            return
        }

        #if targetEnvironment(macCatalyst) || os(macOS)
        XCTAssertEqual("macOS", device["family"] as? String)
        XCTAssertEqual("macOS", os["name"] as? String)

        let osVersion = ProcessInfo().operatingSystemVersion
        XCTAssertEqual("\(osVersion.majorVersion).\(osVersion.minorVersion).\(osVersion.patchVersion)", os["version"] as? String)
        #elseif os(iOS)
        XCTAssertEqual("iOS", device["family"] as? String)
        XCTAssertEqual("iOS", os["name"] as? String)
        XCTAssertEqual(UIDevice.current.systemVersion, os["version"] as? String)
        #elseif os(tvOS)
        XCTAssertEqual("tvOS", device["family"] as? String)
        XCTAssertEqual("tvOS", os["name"] as? String)
        XCTAssertEqual(UIDevice.current.systemVersion, os["version"] as? String)
        #endif

#if !SDK_V10
        XCTAssertEqual(Locale.autoupdatingCurrent.identifier, device["locale"] as? String)
#else
        XCTAssertNil(device["locale"])
#endif
    }

#if !SDK_V10
    private func assertLocaleOnHub(locale: String, hub: SentryHubInternal) {
        let context = hub.scope.contextDictionary as? [String: Any] ?? ["": ""]

        guard let device = context["device"] as? [String: Any] else {
            XCTFail("No device found on context.")
            return
        }

        XCTAssertEqual(locale, device["locale"] as? String)
    }
#endif

    private func advanceTime(bySeconds: TimeInterval) throws {
        try XCTUnwrap(SentryDependencyContainer.sharedInstance().dateProvider as? TestCurrentDateProvider).setDate(date: SentryDependencyContainer.sharedInstance().dateProvider.date().addingTimeInterval(bySeconds))
    }
}

private class DeleteAppHangWhenCheckingExistenceFileManager: SentryFileManager {

    public init(options: Options?, dateProvider: any SentryCurrentDateProvider, dispatchQueueWrapper: SentryDispatchQueueWrapper) throws {
        let helper = try SentryFileManagerHelper(options: options)
        super.init(helper: helper, dateProvider: dateProvider, dispatchQueueWrapper: dispatchQueueWrapper)
    }

    override func appHangEventExists() -> Bool {
        let result = super.appHangEventExists()
        self.deleteAppHangEvent()
        return result
    }
}

class MockCrashDependencies: CrashIntegrationProvider {

    let mockedCrashWrapper: SentryCrashReporter
    let mockedDispatchQueueWrapper: SentryDispatchQueueWrapper
    let mockedFileManager: SentryFileManager?

    init(crashWrapper: SentryCrashReporter, dispatchQueueWrapper: SentryDispatchQueueWrapper, fileManager: SentryFileManager? = nil) {
        self.mockedCrashWrapper = crashWrapper
        self.mockedDispatchQueueWrapper = dispatchQueueWrapper
        self.mockedFileManager = fileManager
    }

    var crashWrapper: SentryCrashReporter {
        mockedCrashWrapper
    }

    var appStateManager: SentryAppStateManager {
        SentryDependencyContainer.sharedInstance().appStateManager
    }

    var fileManager: SentryFileManager? {
        mockedFileManager ?? SentryDependencyContainer.sharedInstance().fileManager
    }

    func finalizePreviousRunSession(
        options: Options,
        crashedLastLaunch: Bool,
        activeDurationSinceLastCrash: TimeInterval
    ) {
        guard let fileManager else {
            return
        }
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        let watchdogLogic = SentryWatchdogTerminationLogic(options: options,
                                                   crashAdapter: mockedCrashWrapper,
                                                   appStateManager: appStateManager)
        let finalizer = PreviousRunSessionFinalizer(
            crashedLastLaunch: crashedLastLaunch,
            activeDurationSinceLastCrash: activeDurationSinceLastCrash,
            isWatchdogTermination: watchdogLogic.isWatchdogTermination,
            fileManager: fileManager,
            dateProvider: dateProvider
        )
#else
        let finalizer = PreviousRunSessionFinalizer(
            crashedLastLaunch: crashedLastLaunch,
            activeDurationSinceLastCrash: activeDurationSinceLastCrash,
            fileManager: fileManager,
            dateProvider: dateProvider
        )
#endif
        finalizer.finalizeIfNeeded()
    }

    var crashReporter: SentryCrashSwift {
        SentryDependencyContainer.sharedInstance().crashReporter
    }

    var dateProvider: SentryCurrentDateProvider {
        SentryDependencyContainer.sharedInstance().dateProvider
    }

    var currentRun: SentryCurrentRun {
        SentryDependencyContainer.sharedInstance().currentRun
    }

    var notificationCenterWrapper: SentryNSNotificationCenterWrapper {
        SentryDependencyContainer.sharedInstance().notificationCenterWrapper
    }

    func getCrashInstallationReporter(_ options: Options) -> SentryCrashInstallationReporter {
        let inAppLogic = SentryInAppLogic(inAppIncludes: options.inAppIncludes)

        return SentryCrashInstallationReporter(
            inAppLogic: inAppLogic,
            crashWrapper: mockedCrashWrapper,
            dispatchQueue: mockedDispatchQueueWrapper,
            startupCrashFlush: SentryStartupCrashFlush(idleGate: SentryReplayRecoveryIdleGate()),
            crashHandlerEventSource: TestEventSources.crashHandlerEventSource()
        )
    }
}

#endif // !SDK_V10
