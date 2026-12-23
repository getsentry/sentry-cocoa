#if os(iOS) || os(tvOS)

@_spi(Private) import SentryTestUtils
#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import _SentryPrivate
import XCTest

class SentryWatchdogTerminationIntegrationTests: XCTestCase {
    private static let dsn = TestConstants.dsnForTestCase(type: SentryWatchdogTerminationIntegrationTests.self)

    private class Fixture {
        let options: Options

        let crashReporterState: TestSentryCrashReporterState
        let fileManager: SentryFileManager
        let processInfoWrapper: MockSentryProcessInfo
        let sysctl: TestSysctl
        let watchdogTerminationAttributesProcessor: TestSentryWatchdogTerminationAttributesProcessor
        let hub: SentryHubInternal
        let scope: Scope
        let appStateManager: SentryAppStateManager

        convenience init() throws {
            let options = Options()
            options.dsn = SentryWatchdogTerminationIntegrationTests.dsn
            options.enableCrashHandler = true
            options.enableWatchdogTerminationTracking = true

            try self.init(options: options)
        }

        init(options: Options) throws {
            self.options = options

            let container = SentryDependencyContainer.sharedInstance()

            let dateProvider = TestCurrentDateProvider()
            let dispatchQueueWrapper = TestSentryDispatchQueueWrapper()

            processInfoWrapper = MockSentryProcessInfo()
            container.processInfoWrapper = processInfoWrapper
            sysctl = TestSysctl()
            container.sysctlWrapper = sysctl

            crashReporterState = TestSentryCrashReporterState()
            container.activeCrashReporterStateOverride = crashReporterState

            fileManager = try SentryFileManager(
                options: options,
                dateProvider: dateProvider,
                dispatchQueueWrapper: dispatchQueueWrapper
            )
            container.fileManager = fileManager

            let notificationCenterWrapper = TestNSNotificationCenterWrapper()
            container.dispatchQueueWrapper = dispatchQueueWrapper
            container.notificationCenterWrapper = notificationCenterWrapper
            appStateManager = SentryAppStateManager(releaseName: options.releaseName, dependencies: container)
            container.appStateManager = appStateManager
            appStateManager.start()

            let scopeContextPersistentStore = try XCTUnwrap(TestSentryScopePersistentStore(fileManager: fileManager))
            watchdogTerminationAttributesProcessor = TestSentryWatchdogTerminationAttributesProcessor(
                withDispatchQueueWrapper: dispatchQueueWrapper,
                scopePersistentStore: scopeContextPersistentStore
            )
            container.watchdogTerminationAttributesProcessor = watchdogTerminationAttributesProcessor

            let client = TestClient(options: options)
            scope = Scope()
            hub = SentryHubInternal(client: client, andScope: scope, activeCrashReporterState: crashReporterState, andDispatchQueue: dispatchQueueWrapper)
            SentrySDKInternal.setCurrentHub(hub)
        }

        func getSut() -> SentryWatchdogTerminationTrackingIntegration<SentryDependencyContainer>? {
            SentryWatchdogTerminationTrackingIntegration(
                with: options,
                dependencies: SentryDependencyContainer.sharedInstance()
            )
        }

        @available(*, deprecated, message: "Testing deprecated watchdog terminations V2 option")
        func getSutUsingNewHangTracker() -> SentryWatchdogTerminationTrackingIntegration<SentryDependencyContainer>? {
            options.experimental.enableWatchdogTerminationsV2 = true
            return getSut()
        }
    }

    private var fixture: Fixture!
    private var sut: SentryWatchdogTerminationTrackingIntegration<SentryDependencyContainer>!

    override func setUpWithError() throws {
        super.setUp()

        fixture = try Fixture()

        // Make sure that the XCTestConfigurationFilePath is not set.
        fixture.processInfoWrapper.overrides.environment = [:]
    }

    override func tearDown() {
        sut?.uninstall()
        fixture.appStateManager.stop()
        fixture.fileManager.deleteAllFolders()
        // swiftlint:disable:next avoid_clear_test_state - just disabled to allow adding the SwiftLint rule. Please double check if you can remove this when touching this.
        clearTestState()
        super.tearDown()
    }

    // This unit test reflects the behaviour when installing the integration from unit tests.
    func testInit_withXCTestConfigurationFilePathInProcessEnvironment_shouldReturnNil() throws {
        // -- Arrange --
        // Make sure that the XCTestConfigurationFilePath is set.
        fixture.processInfoWrapper.overrides.environment = [
            "XCTestConfigurationFilePath": "test_configuration_file_path"
        ]

        // -- Act --
        let container = SentryDependencyContainer.sharedInstance()
        let sut = SentryWatchdogTerminationTrackingIntegration(with: fixture.options, dependencies: container)

        // -- Assert --
        XCTAssertNil(sut)
    }

    func testInit_withTestConfigurationFilePathDefined_shouldReturnNil() {
        // -- Arrange --
        // Make sure that the XCTestConfigurationFilePath is set.
        fixture.processInfoWrapper.overrides.environment = [
            "XCTestConfigurationFilePath": "test_configuration_file_path"
        ]

        // -- Act --
        let container = SentryDependencyContainer.sharedInstance()
        let sut = SentryWatchdogTerminationTrackingIntegration(with: fixture.options, dependencies: container)

        // -- Assert --
        XCTAssertNil(sut)
    }

    func testInit_withOptionEnableWatchdogTerminationTrackingDisabled_shouldReturnNil() throws {
        // -- Arrange --
        let options = fixture.options
        options.enableWatchdogTerminationTracking = false

        let fixture = try Fixture(options: options)

        // -- Act --
        let container = SentryDependencyContainer.sharedInstance()
        let sut = SentryWatchdogTerminationTrackingIntegration(with: fixture.options, dependencies: container)

        // -- Assert --
        XCTAssertNil(sut)
    }

    func testInit_withOptionEnableCrashHandlerDisabled_shouldReturnNil() throws {
        // -- Arrange --
        let options = fixture.options
        options.enableCrashHandler = false

        let fixture = try Fixture(options: options)

        // -- Act --
        let container = SentryDependencyContainer.sharedInstance()
        let sut = SentryWatchdogTerminationTrackingIntegration(with: fixture.options, dependencies: container)

        // -- Assert --
        XCTAssertNil(sut)
    }

    func testInit_runningInNotificationServiceExtension_shouldReturnNil() throws {
        // -- Arrange --
        let infoPlistWrapper = TestInfoPlistWrapper()
        infoPlistWrapper.mockGetAppValueDictionaryReturnValue(
            forKey: SentryInfoPlistKey.extension.rawValue,
            value: ["NSExtensionPointIdentifier": "com.apple.usernotifications.service"]
        )
        SentryDependencyContainer.sharedInstance().extensionDetector = SentryExtensionDetector(infoPlistWrapper: infoPlistWrapper)
        defer { clearTestState() } // swiftlint:disable:this avoid_clear_test_state - just disabled to allow adding the SwiftLint rule. Please double check if you can remove this when touching this.

        // -- Act --
        let sut = fixture.getSut()

        // -- Assert --
        XCTAssertNil(sut, "Should not install watchdog termination tracking in a Notification Service Extension")
    }

    func testInit_runningInWidgetExtension_shouldReturnNil() throws {
        // -- Arrange --
        let infoPlistWrapper = TestInfoPlistWrapper()
        infoPlistWrapper.mockGetAppValueDictionaryReturnValue(
            forKey: SentryInfoPlistKey.extension.rawValue,
            value: ["NSExtensionPointIdentifier": "com.apple.widgetkit-extension"]
        )
        SentryDependencyContainer.sharedInstance().extensionDetector = SentryExtensionDetector(infoPlistWrapper: infoPlistWrapper)
        defer { clearTestState() } // swiftlint:disable:this avoid_clear_test_state - just disabled to allow adding the SwiftLint rule. Please double check if you can remove this when touching this.

        // -- Act --
        let sut = fixture.getSut()

        // -- Assert --
        XCTAssertNil(sut, "Should not install watchdog termination tracking in a Widget extension")
    }

    func testInit_runningInContactProviderExtension_shouldReturnNil() throws {
        // -- Arrange --
        let infoPlistWrapper = TestInfoPlistWrapper()
        infoPlistWrapper.mockGetAppValueDictionaryThrowError(
            forKey: "NSExtension",
            error: SentryInfoPlistError.keyNotFound(key: "NSExtension")
        )
        infoPlistWrapper.mockGetAppValueDictionaryReturnValue(
            forKey: "EXAppExtensionAttributes",
            value: ["EXExtensionPointIdentifier": "com.apple.contact.provider.extension"]
        )
        SentryDependencyContainer.sharedInstance().extensionDetector = SentryExtensionDetector(infoPlistWrapper: infoPlistWrapper)
        defer { clearTestState() } // swiftlint:disable:this avoid_clear_test_state - just disabled to allow adding the SwiftLint rule. Please double check if you can remove this when touching this.

        // -- Act --
        let sut = fixture.getSut()

        // -- Assert --
        XCTAssertNil(sut, "Should not install watchdog termination tracking in a Contact Provider extension")
    }

    func testInit_runningInUnknownExtension_shouldInstall() throws {
        // -- Arrange --
        let infoPlistWrapper = TestInfoPlistWrapper()
        infoPlistWrapper.mockGetAppValueDictionaryReturnValue(
            forKey: SentryInfoPlistKey.extension.rawValue,
            value: ["NSExtensionPointIdentifier": "com.apple.unknown-extension"]
        )
        SentryDependencyContainer.sharedInstance().extensionDetector = SentryExtensionDetector(infoPlistWrapper: infoPlistWrapper)
        defer { clearTestState() } // swiftlint:disable:this avoid_clear_test_state - just disabled to allow adding the SwiftLint rule. Please double check if you can remove this when touching this.

        // -- Act --
        let sut = fixture.getSut()

        // -- Assert --
        XCTAssertNotNil(sut, "Should install watchdog termination tracking in an unknown extension type")
    }

    func testInit_whenNoUnitTests_trackerInitialized() throws {
        let dependencies = MockDependencies()
        _ = SentryWatchdogTerminationTrackingIntegration(with: fixture.options, dependencies: dependencies)

        XCTAssertTrue(dependencies.getWatchdogTerminationTrackerCalled)
        XCTAssertTrue(dependencies.getWatchdogTerminationBreadcrumbProcessorCalled)
    }

    func testInit_shouldAddScopeObserverToHub() throws {
        // -- Arrange --
        // Check pre-condition
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setContextInvocations.count, 0)
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setUserInvocations.count, 0)
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setDistInvocations.count, 0)
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setEnvironmentInvocations.count, 0)
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setTagsInvocations.count, 0)
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setExtrasInvocations.count, 0)
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setFingerprintInvocations.count, 0)

        // -- Act --
        _ = fixture.getSut()
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setContextInvocations.count, 1)
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setUserInvocations.count, 1)
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setDistInvocations.count, 1)
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setEnvironmentInvocations.count, 1)
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setExtrasInvocations.count, 1)
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setFingerprintInvocations.count, 1)
        fixture.scope.setContext(value: ["key": "value"], key: "foo")
        fixture.scope.setUser(User(userId: "user1234"))
        fixture.scope.setDist("dist-124")
        fixture.scope.setEnvironment("test")
        fixture.scope.setTags(["tag1": "value1", "tag2": "value2"])
        fixture.scope.setExtras(["key": "value"])
        fixture.scope.setFingerprint(["fingerprint1", "fingerprint2"])

        // -- Assert --
        // As the instance of the scope observer is dynamically created by the dependency container,
        // we extend the tested scope by expecting the scope observer to forward the context to the
        // context processor and assert that it was called.
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setContextInvocations.count, 2)
        let contextInvocation = try XCTUnwrap(fixture.watchdogTerminationAttributesProcessor.setContextInvocations.last)
        XCTAssertEqual(contextInvocation?["foo"] as? [String: String], ["key": "value"])
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setUserInvocations.count, 2)
        let userInvocation = try XCTUnwrap(fixture.watchdogTerminationAttributesProcessor.setUserInvocations.last)
        XCTAssertEqual(userInvocation?.userId, "user1234")
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setDistInvocations.count, 2)
        let distInvocation = try XCTUnwrap(fixture.watchdogTerminationAttributesProcessor.setDistInvocations.last)
        XCTAssertEqual(distInvocation, "dist-124")
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setEnvironmentInvocations.count, 2)
        let envInvocation = try XCTUnwrap(fixture.watchdogTerminationAttributesProcessor.setEnvironmentInvocations.last)
        XCTAssertEqual(envInvocation, "test")
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setTagsInvocations.count, 2)
        let tagsInvocation = try XCTUnwrap(fixture.watchdogTerminationAttributesProcessor.setTagsInvocations.last)
        XCTAssertEqual(tagsInvocation, ["tag1": "value1", "tag2": "value2"])
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setExtrasInvocations.count, 2)
        let extrasInvocation = try XCTUnwrap(fixture.watchdogTerminationAttributesProcessor.setExtrasInvocations.last)
        XCTAssertEqual(extrasInvocation?["key"] as? String, "value")
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setFingerprintInvocations.count, 2)
    }

    func testInit_whenContextHasNonStringFieldKey_shouldSeedNilAndKeepObserving() throws {
        // -- Arrange --
        fixture.scope.contextDictionary["app"] = [42: "value"] as NSDictionary

        // -- Act --
        sut = try XCTUnwrap(fixture.getSut())
        fixture.scope.setContext(value: ["name": "test"], key: "app")

        // -- Assert --
        let contexts = fixture.watchdogTerminationAttributesProcessor.setContextInvocations
        XCTAssertEqual(contexts.count, 2)
        XCTAssertNil(try XCTUnwrap(contexts.first))
        let latest = try XCTUnwrap(contexts.last)
        XCTAssertEqual(latest?["app"]?["name"] as? String, "test")
    }

    func testInit_whenFlagAlreadyRecorded_shouldSeedAndRepublishOnlyOnce() throws {
        // -- Arrange --
        let scope = fixture.scope
        let processor = fixture.watchdogTerminationAttributesProcessor
        scope.addFeatureFlag(name: "checkout", result: true)

        // -- Act --
        sut = try XCTUnwrap(fixture.getSut())
        XCTAssertEqual(processor.setContextInvocations.count, 1)
        scope.addFeatureFlag(name: "checkout", result: true)
        scope.addFeatureFlag(name: "checkout", result: true)

        // -- Assert --
        let contexts = processor.setContextInvocations.invocations
        XCTAssertEqual(contexts.count, 2)
        for context in contexts {
            let values = try XCTUnwrap(context?["flags"]?["values"] as? [[String: Any]])
            XCTAssertEqual(values.first?["result"] as? Bool, true)
        }
    }

    func testInit_whenFlagChangesDuringContextSeed_shouldRestoreLatestFlag() throws {
        // -- Arrange --
        let scope = fixture.scope
        let processor = fixture.watchdogTerminationAttributesProcessor
        processor.beforeSetContext = { context in
            guard context?["flags"] == nil else { return }
            scope.addFeatureFlag(name: "checkout", result: true)
        }
        defer { processor.beforeSetContext = nil }

        // -- Act --
        sut = try XCTUnwrap(fixture.getSut())
        scope.addFeatureFlag(name: "checkout", result: true)
        scope.addFeatureFlag(name: "checkout", result: true)

        // -- Assert --
        let publishedResults = processor.setContextInvocations.invocations.map { context in
            let values = context?["flags"]?["values"] as? [[String: Any]]
            return values?.first?["result"] as? Bool
        }
        XCTAssertEqual(publishedResults, [true, nil, true])
    }

    func testInit_shouldSetCurrentContextOnScopeObserver() throws {
        // -- Arrange --
        fixture.scope.contextDictionary = ["foo": ["key": "value"]]
        fixture.scope.userObject = User(userId: "user1234")
        fixture.scope.distString = "dist-124"
        fixture.scope.environmentString = "test"
        fixture.scope.tagDictionary = ["tag1": "value1", "tag2": "value2"]
        fixture.scope.propagationContext = SentryPropagationContext(traceId: SentryId(uuidString: "12345678123456781234567812345678"), spanId: SpanId(value: "1234567812345678"))
        fixture.scope.extraDictionary = ["key": "value"]
        fixture.scope.fingerprintArray = ["fingerprint1", "fingerprint2"]

        // Check pre-condition
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setContextInvocations.count, 0)
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setUserInvocations.count, 0)
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setDistInvocations.count, 0)
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setEnvironmentInvocations.count, 0)
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setTagsInvocations.count, 0)
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setExtrasInvocations.count, 0)
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setFingerprintInvocations.count, 0)

        // -- Act --
        _ = fixture.getSut()

        // -- Assert --
        // As the instance of the scope observer is dynamically created by the dependency container,
        // we extend the tested scope by expecting the scope observer to forward the context to the
        // context processor and assert that it was called.
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setContextInvocations.count, 1)
        let contextInvocation = try XCTUnwrap(fixture.watchdogTerminationAttributesProcessor.setContextInvocations.first)
        XCTAssertEqual(contextInvocation as? [String: [String: String]]?, ["foo": ["key": "value"]])
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setUserInvocations.count, 1)
        let userInvocation = try XCTUnwrap(fixture.watchdogTerminationAttributesProcessor.setUserInvocations.last)
        XCTAssertEqual(userInvocation?.userId, "user1234")
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setDistInvocations.count, 1)
        let distInvocation = try XCTUnwrap(fixture.watchdogTerminationAttributesProcessor.setDistInvocations.last)
        XCTAssertEqual(distInvocation, "dist-124")
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setEnvironmentInvocations.count, 1)
        let envInvocation = try XCTUnwrap(fixture.watchdogTerminationAttributesProcessor.setEnvironmentInvocations.last)
        XCTAssertEqual(envInvocation, "test")
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setExtrasInvocations.count, 1)
        let extrasInvocation = try XCTUnwrap(fixture.watchdogTerminationAttributesProcessor.setExtrasInvocations.last)
        XCTAssertEqual(extrasInvocation?["key"] as? String, "value")
        XCTAssertEqual(fixture.watchdogTerminationAttributesProcessor.setFingerprintInvocations.count, 1)
    }

    @available(*, deprecated, message: "Testing deprecated watchdog terminations V2 option")
    func testInit_whenAppHangsV3Selected_shouldNotStartLegacyHangTracking() throws {
        for watchdogV2 in [false, true] {
            // -- Arrange --
            let delayTracker = MockRunLoopDelayTracker()
            let dependencies = MockDependenciesWithControllableDelayTracker(delayTracker: delayTracker)
            let options = fixture.options
            options.experimental.hangs.enableV3 = true
            options.experimental.enableWatchdogTerminationsV2 = watchdogV2

            // -- Act --
            let integration = try XCTUnwrap(SentryWatchdogTerminationTrackingIntegration(with: options, dependencies: dependencies))
            defer { integration.uninstall() }
            delayTracker.simulateDelay(duration: 3, ongoing: true)

            // -- Assert --
            XCTAssertEqual(dependencies.anrTrackerRequests.count, 0)
            XCTAssertFalse(try XCTUnwrap(fixture.fileManager.readAppState()).isANROngoing)
        }
    }

    func testV3Observation_whenHangReachesReportingThreshold_shouldNotSetLegacyANRFlag() throws {
        // -- Arrange --
        let delayTracker = MockRunLoopDelayTracker()
        let dependencies = MockDependenciesWithControllableDelayTracker(delayTracker: delayTracker)
        let options = fixture.options
        options.experimental.hangs.enableV3 = true
        let v3 = try XCTUnwrap(SentryHangTrackingV3Integration(with: options, dependencies: dependencies))
        defer { v3.uninstall() }
        dependencies.notificationCenterWrapper.post(Notification(name: UIApplication.didBecomeActiveNotification))

        // -- Act --
        delayTracker.simulateDelay(duration: 1, ongoing: true)

        // -- Assert --
        XCTAssertFalse(try XCTUnwrap(fixture.fileManager.readAppState()).isANROngoing)
    }

    func testANRDetected_UpdatesAppStateToTrue() throws {
        // -- Arrange --
        fixture.sysctl.internalIsBeingTraced = false
        let sut = try XCTUnwrap(fixture.getSut())

        // -- Act --
        sut.anrDetected(type: .unknown)

        // -- Assert --
        let appState = try XCTUnwrap(fixture.fileManager.readAppState())
        XCTAssertTrue(appState.isANROngoing)
    }

    @available(*, deprecated, message: "Testing deprecated watchdog terminations V2 option")
    func testANRDetected_NewHangTracker_UpdatesAppStateToTrue() throws {
        // -- Arrange --
        fixture.sysctl.internalIsBeingTraced = false
        let sut = try XCTUnwrap(fixture.getSutUsingNewHangTracker())

        // -- Act --
        sut.hangStarted()

        // -- Assert --
        let appState = try XCTUnwrap(fixture.fileManager.readAppState())
        XCTAssertTrue(appState.isANROngoing)
    }

    func testANRStopped_UpdatesAppStateToFalse() throws {
        // -- Arrange --
        fixture.sysctl.internalIsBeingTraced = false
        let sut = try XCTUnwrap(fixture.getSut())

        // -- Act --
        sut.anrStopped(result: nil)

        // -- Assert --
        let appState = try XCTUnwrap(fixture.fileManager.readAppState())
        XCTAssertFalse(appState.isANROngoing)
    }

    @available(*, deprecated, message: "Testing deprecated watchdog terminations V2 option")
    func testANRStopped_NewHangTracker_UpdatesAppStateToFalse() throws {
        // -- Arrange --
        fixture.sysctl.internalIsBeingTraced = false
        let sut = try XCTUnwrap(fixture.getSutUsingNewHangTracker())
        sut.hangStarted()

        // -- Act --
        sut.hangStopped()

        // -- Assert --
        let appState = try XCTUnwrap(fixture.fileManager.readAppState())
        XCTAssertFalse(appState.isANROngoing)
    }

    @available(*, deprecated, message: "Testing deprecated watchdog terminations V2 option")
    func testHangObserver_DurationBelowThreshold_DoesNotUpdateAppState() throws {
        // -- Arrange --
        let mockDelayTracker = MockRunLoopDelayTracker()
        let dependencies = MockDependenciesWithControllableDelayTracker(delayTracker: mockDelayTracker)

        // Set a specific timeout interval
        let timeoutInterval: TimeInterval = 2.0
        let options = fixture.options
        options.appHangTimeoutInterval = timeoutInterval
        options.experimental.enableWatchdogTerminationsV2 = true

        // -- Act --
        let integration = SentryWatchdogTerminationTrackingIntegration(with: options, dependencies: dependencies)

        // Simulate a hang with duration exactly at the threshold (not greater than)
        mockDelayTracker.simulateDelay(duration: timeoutInterval, ongoing: true)

        // -- Assert --
        let appState = try XCTUnwrap(fixture.fileManager.readAppState())
        XCTAssertFalse(appState.isANROngoing, "App state should NOT be updated when hang duration equals threshold")
        XCTAssertNotNil(integration)
    }

    @available(*, deprecated, message: "Testing deprecated watchdog terminations V2 option")
    func testHangObserver_DurationAboveThreshold_UpdatesAppState() throws {
        // -- Arrange --
        let mockDelayTracker = MockRunLoopDelayTracker()
        let dependencies = MockDependenciesWithControllableDelayTracker(delayTracker: mockDelayTracker)

        // Set a specific timeout interval
        let timeoutInterval: TimeInterval = 2.0
        let options = fixture.options
        options.appHangTimeoutInterval = timeoutInterval
        options.experimental.enableWatchdogTerminationsV2 = true

        // -- Act --
        let integration = SentryWatchdogTerminationTrackingIntegration(with: options, dependencies: dependencies)

        // Simulate a hang with duration greater than the threshold
        mockDelayTracker.simulateDelay(duration: timeoutInterval + 0.1, ongoing: true)

        // -- Assert --
        let appState = try XCTUnwrap(fixture.fileManager.readAppState())
        XCTAssertTrue(appState.isANROngoing, "App state should be updated when hang duration exceeds threshold")
        XCTAssertNotNil(integration)
    }

    @available(*, deprecated, message: "Testing deprecated watchdog terminations V2 option")
    func testHangObserver_DurationBelowThreshold_HangStopped_DoesNotUpdateAppState() throws {
        // -- Arrange --
        let mockDelayTracker = MockRunLoopDelayTracker()
        let dependencies = MockDependenciesWithControllableDelayTracker(delayTracker: mockDelayTracker)

        let timeoutInterval: TimeInterval = 2.0
        let options = fixture.options
        options.appHangTimeoutInterval = timeoutInterval
        options.experimental.enableWatchdogTerminationsV2 = true

        // -- Act --
        let integration = SentryWatchdogTerminationTrackingIntegration(with: options, dependencies: dependencies)

        // Simulate a hang stop with duration below threshold
        mockDelayTracker.simulateDelay(duration: timeoutInterval - 0.5, ongoing: false)

        // -- Assert --
        let appState = try XCTUnwrap(fixture.fileManager.readAppState())
        // Since hangStarted was never called (duration was below threshold), isANROngoing should still be false
        XCTAssertFalse(appState.isANROngoing)
        XCTAssertNotNil(integration)
    }

    @available(*, deprecated, message: "Testing deprecated watchdog terminations V2 option")
    func testHangObserver_ZeroAppHangTimeoutInterval_UsesDefaultThreshold() throws {
        // -- Arrange --
        let mockDelayTracker = MockRunLoopDelayTracker()
        let dependencies = MockDependenciesWithControllableDelayTracker(delayTracker: mockDelayTracker)

        let options = fixture.options
        // 0 is invalid; the SDK resets it to the default of 2 seconds.
        options.appHangTimeoutInterval = 0
        options.experimental.enableWatchdogTerminationsV2 = true

        // -- Act --
        let integration = SentryWatchdogTerminationTrackingIntegration(with: options, dependencies: dependencies)

        // A delay below the default threshold of 2 seconds must not be reported as a hang.
        mockDelayTracker.simulateDelay(duration: 0.5, ongoing: true)

        // -- Assert --
        let appState = try XCTUnwrap(fixture.fileManager.readAppState())
        XCTAssertFalse(appState.isANROngoing)
        XCTAssertNotNil(integration)
    }

    func testUninstall_shouldFlushAndCloseBreadcrumbProcessor() throws {
        // -- Arrange --
        let breadcrumbProcessor = MockWatchdogTerminationBreadcrumbProcessor()
        let dependencies = MockDependencies(breadcrumbProcessor: breadcrumbProcessor)
        let sut = try XCTUnwrap(
            SentryWatchdogTerminationTrackingIntegration(with: fixture.options, dependencies: dependencies)
        )

        // -- Act --
        sut.uninstall()

        // -- Assert --
        XCTAssertEqual(breadcrumbProcessor.flushAndCloseInvocations.count, 1)
    }
}

typealias MockDependenciesProtocol = ANRTrackerBuilder & ProcessInfoProvider & AppHangTrackerProvider & AppStateManagerProvider & WatchdogTerminationTrackerBuilder & ExtensionDetectorProvider & DateProviderProvider & ApplicationProvider & WatchdogTerminationAttributesProcessorProvider & WatchdogTerminationBreadcrumbProcessorProvider
private class MockDependencies: MockDependenciesProtocol {

    private let injectedBreadcrumbProcessor: SentryWatchdogTerminationBreadcrumbProcessor?

    init(breadcrumbProcessor: SentryWatchdogTerminationBreadcrumbProcessor? = nil) {
        injectedBreadcrumbProcessor = breadcrumbProcessor
    }

    func getANRTracker(_ interval: TimeInterval) -> SentryANRTracker {
        SentryDependencyContainer.sharedInstance().getANRTracker(interval)
    }

    var dateProvider: SentryCurrentDateProvider { TestCurrentDateProvider() }

    func application() -> SentryApplication? { nil }

    struct TestRunLoopObserver: SentryRunLoopObserver { }

    private func createObserver(_ allocator: CFAllocator?, _ activities: CFOptionFlags, _ repeats: Bool, _ order: CFIndex, _ block: ((TestRunLoopObserver?, CFRunLoopActivity) -> Void)?) -> TestRunLoopObserver {
        return TestRunLoopObserver()
    }

    private func addObserver(_ rl: CFRunLoop?, _ observer: TestRunLoopObserver?, _ mode: CFRunLoopMode?) { }

    private func removeObserver(_ rl: CFRunLoop?, _ observer: TestRunLoopObserver?, _ mode: CFRunLoopMode?) { }

    lazy var appHangTracker: SentryAppHangTracker = {
        let runLoopDelayTracker = SentryDefaultRunLoopDelayTracker(
            dependencies: self,
            createObserver: createObserver,
            addObserver: addObserver,
            removeObserver: removeObserver,
            queue: DispatchQueue(label: "io.sentry.test-queue")
        )
        return SentryDefaultAppHangTracker(runLoopDelayTracker: runLoopDelayTracker, options: SentryHangOptions(), dependencies: SentryDependencyContainer.sharedInstance())
    }()

    var processInfoWrapper: any SentryProcessInfoSource {
        SentryDependencyContainer.sharedInstance().processInfoWrapper
    }

    var appStateManager: SentryAppStateManager {
        SentryDependencyContainer.sharedInstance().appStateManager
    }

    var watchdogTerminationAttributesProcessor: SentryWatchdogTerminationAttributesProcessor {
        SentryDependencyContainer.sharedInstance().watchdogTerminationAttributesProcessor
    }

    var getWatchdogTerminationTrackerCalled: Bool = false
    func getWatchdogTerminationTracker(_ options: Options) -> SentryWatchdogTerminationTracker? {
        getWatchdogTerminationTrackerCalled = true
        return SentryDependencyContainer.sharedInstance().getWatchdogTerminationTracker(options)
    }

    var getWatchdogTerminationBreadcrumbProcessorCalled: Bool = false
    func getWatchdogTerminationBreadcrumbProcessor(_ options: Options) -> SentryWatchdogTerminationBreadcrumbProcessor? {
        getWatchdogTerminationBreadcrumbProcessorCalled = true
        if let injectedBreadcrumbProcessor {
            return injectedBreadcrumbProcessor
        }
        return SentryDependencyContainer.sharedInstance().getWatchdogTerminationBreadcrumbProcessor(options)
    }

    var extensionDetector: SentryExtensionDetector {
        SentryDependencyContainer.sharedInstance().extensionDetector
    }
}

/// A mock run loop delay tracker that allows manual triggering of delay events
private class MockRunLoopDelayTracker: SentryRunLoopDelayTracker {
    private var observers: [SentryRunLoopDelayTrackerObserverToken: SentryRunLoopDelayTrackerHandler] = [:]

    func addObserver(handler: @escaping SentryRunLoopDelayTrackerHandler) -> SentryRunLoopDelayTrackerObserverToken {
        let token = SentryRunLoopDelayTrackerObserverToken()
        observers[token] = handler
        return token
    }

    func removeObserver(token: SentryRunLoopDelayTrackerObserverToken) {
        observers.removeValue(forKey: token)
    }

    func simulateDelay(duration: TimeInterval, ongoing: Bool) {
        let delay = SentryRunLoopDelay(duration: duration, isOngoing: ongoing, observedAt: TestCurrentDateProvider.defaultStartingDate)
        for observer in observers.values {
            observer(delay)
        }
    }
}

/// Mock dependencies that use a controllable MockRunLoopDelayTracker wrapped in a real
/// SentryDefaultAppHangTracker, so per-observer threshold logic is exercised.
typealias ControllableDelayTrackerMockDependenciesProtocol = SentryHangTrackingV3IntegrationDependencies & ANRTrackerBuilder & ProcessInfoProvider & WatchdogTerminationTrackerBuilder & WatchdogTerminationAttributesProcessorProvider & WatchdogTerminationBreadcrumbProcessorProvider
private class MockDependenciesWithControllableDelayTracker: ControllableDelayTrackerMockDependenciesProtocol {

    let notificationCenterWrapper: SentryNSNotificationCenterWrapper = NotificationCenter()
    let dispatchQueueWrapper: SentryDispatchQueueWrapper = TestSentryDispatchQueueWrapper()
    func application() -> SentryApplication? { nil }

    let dateProvider: SentryCurrentDateProvider = SentryDependencyContainer.sharedInstance().dateProvider

    var appHangStore: SentryAppHangStore? { SentryDependencyContainer.sharedInstance().appHangStore }

    let anrTrackerRequests = Invocations<TimeInterval>()

    func getANRTracker(_ interval: TimeInterval) -> SentryANRTracker {
        anrTrackerRequests.record(interval)
        return SentryDependencyContainer.sharedInstance().getANRTracker(interval)
    }

    let appHangTracker: SentryAppHangTracker

    init(delayTracker: MockRunLoopDelayTracker) {
        self.appHangTracker = SentryDefaultAppHangTracker(runLoopDelayTracker: delayTracker, options: SentryHangOptions(), dependencies: SentryDependencyContainer.sharedInstance())
    }

    var processInfoWrapper: any SentryProcessInfoSource {
        SentryDependencyContainer.sharedInstance().processInfoWrapper
    }

    var appStateManager: SentryAppStateManager {
        SentryDependencyContainer.sharedInstance().appStateManager
    }

    var watchdogTerminationAttributesProcessor: SentryWatchdogTerminationAttributesProcessor {
        SentryDependencyContainer.sharedInstance().watchdogTerminationAttributesProcessor
    }

    func getWatchdogTerminationTracker(_ options: Options) -> SentryWatchdogTerminationTracker? {
        return SentryDependencyContainer.sharedInstance().getWatchdogTerminationTracker(options)
    }

    func getWatchdogTerminationBreadcrumbProcessor(_ options: Options) -> SentryWatchdogTerminationBreadcrumbProcessor? {
        return SentryDependencyContainer.sharedInstance().getWatchdogTerminationBreadcrumbProcessor(options)
    }

    var extensionDetector: SentryExtensionDetector {
        SentryDependencyContainer.sharedInstance().extensionDetector
    }
}

#endif // os(iOS) || os(tvOS)
