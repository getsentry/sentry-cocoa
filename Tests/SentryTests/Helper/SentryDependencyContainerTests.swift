@_spi(Private) import SentryTestUtils
@_spi(Private) @testable import Sentry
import _SentryPrivate
import XCTest

final class SentryDependencyContainerTests: XCTestCase {

    private static let dsn = TestConstants.dsnAsString(username: "SentryDependencyContainerTests")

    override func tearDown() {
        SentryDependencyContainer.reset()
    }

#if os(iOS) || os(tvOS)
    func testReset_CallsFramesTrackerStop() throws {
        let framesTracker = SentryDependencyContainer.sharedInstance().framesTracker
        framesTracker.start()
        SentryDependencyContainer.reset()

        XCTAssertFalse(framesTracker.isRunning)
    }

    func testApplicationStateProvider_whenUsingUIKit_shouldUseThreadsafeApplication() {
        let container = SentryDependencyContainer.sharedInstance()

        XCTAssertIdentical(container.applicationStateProvider, container.threadsafeApplication)
    }

    // Regression test for getsentry/sentry-react-native#6497: `screenshotSource`
    // must not permanently cache `nil` when it is first accessed before
    // `startOptions` is set. Hybrid SDKs (e.g. React Native) touch
    // `SentrySDK.internal` — which reads `screenshotSource` — before
    // `SentrySDK.start`. When `screenshotSource` was a `lazy var`, that first
    // pre-start access cached `nil` for the whole process, breaking all iOS
    // screenshot capture (Feedback Widget, attachScreenshot, captureScreenshot).
    func testScreenshotSource_AccessedBeforeStartOptions_RebuildsAfterStart() throws {
        // `reset()` gives a fresh container (clearing the cached `_screenshotSource`)
        // but intentionally preserves `startOptions`, so force the pre-start state
        // explicitly to make this test independent of other tests' ordering.
        SentryDependencyContainer.reset()
        let sut = SentryDependencyContainer.sharedInstance()
        sut.startOptions = nil

        // Accessed before `startOptions` is set: `nil` is expected here...
        XCTAssertNil(sut.screenshotSource)

        // ...but it must not be cached. Once the options are set (SDK start), the
        // source must be (re)built. With the previous `lazy var` it stayed `nil`.
        let options = Options()
        options.dsn = SentryDependencyContainerTests.dsn
        sut.startOptions = options

        XCTAssertNotNil(sut.screenshotSource)

        sut.startOptions = nil
        SentryDependencyContainer.reset()
    }
#endif

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
    func testUIViewControllerPerformanceTracker_whenStartOptionsSet_shouldUseSwizzleClassNameExcludes() {
        // -- Arrange --
        let options = Options()
        options.swizzleClassNameExcludes = ["Excluded"]
        let sut = SentryDependencyContainer()
        sut.startOptions = options

        // -- Act --
        let tracker = sut.uiViewControllerPerformanceTracker

        // -- Assert --
        XCTAssertEqual(tracker.swizzleClassNameExcludes, ["Excluded"])
    }
#endif

    /// `SentrySDK.start` needs the file manager before it binds the client to the hub.
    func testFileManager_whenNoClientBound_shouldUseStartOptions() throws {
        // -- Arrange --
        SentrySDKInternal.setCurrentHub(nil)
        let options = Options()
        options.dsn = SentryDependencyContainerTests.dsn
        let sut = SentryDependencyContainer()
        sut.startOptions = options

        // -- Act --
        let fileManager = try XCTUnwrap(sut.fileManager)

        // -- Assert --
        let dsnHash = try XCTUnwrap(options.parsedDsn).getHash()
        XCTAssertTrue(fileManager.sentryPath.hasSuffix(dsnHash))
    }

    func testHubCurrentOptions_whenNoClientBound_shouldIgnoreStartOptions() {
        // -- Arrange --
        SentrySDKInternal.setCurrentHub(nil)
        SentrySDK.setStart(with: Options())
        defer { SentrySDK.setStart(with: nil) }

        // -- Act --
        let options = SentryDependencyContainer.sharedInstance().hub.currentOptions

        // -- Assert --
        XCTAssertNil(options)
    }

    /// The network tracker reads the options for every task, also after the SDK is closed.
    func testHubCurrentOptions_whenNoHubExists_shouldNotCreateHub() {
        // -- Arrange --
        SentrySDKInternal.setCurrentHub(nil)

        // -- Act --
        let options = SentryDependencyContainer.sharedInstance().hub.currentOptions

        // -- Assert --
        XCTAssertNil(options)
        XCTAssertNil(SentrySDKInternal.existingCurrentHub())
    }

    func testReset_whenStartOptionsSet_shouldKeepStartOptions() {
        // -- Arrange --
        let options = Options()
        SentryDependencyContainer.sharedInstance().startOptions = options
        defer { SentryDependencyContainer.sharedInstance().startOptions = nil }

        // -- Act --
        SentryDependencyContainer.reset()

        // -- Assert --
        XCTAssertIdentical(SentryDependencyContainer.sharedInstance().startOptions, options)
    }

    /// A lazy dependency builder holds the container's lock for as long as it runs. Readers of the
    /// start options, such as SwiftUI views on the main thread, must not wait for it.
    func testStartOptions_whenLazyDependencyIsBeingBuilt_shouldNotBlock() {
        // -- Arrange --
        let options = Options()
        let sut = SentryDependencyContainer()
        sut.startOptions = options
        let builderStarted = expectation(description: "builder started")
        let optionsRead = expectation(description: "options read")
        let builderMayFinish = DispatchSemaphore(value: 0)
        let readOptions = SentryMutex<Options?>(nil)

        // -- Act --
        DispatchQueue.global().async {
            sut.withDependencyLockForTesting {
                builderStarted.fulfill()
                builderMayFinish.wait()
            }
        }
        wait(for: [builderStarted], timeout: 5)
        DispatchQueue.global().async {
            let read = sut.startOptions
            readOptions.withLock { $0 = read }
            optionsRead.fulfill()
        }
        let result = XCTWaiter().wait(for: [optionsRead], timeout: 2)
        builderMayFinish.signal()

        // -- Assert --
        XCTAssertEqual(result, .completed)
        XCTAssertIdentical(readOptions.withLock { $0 }, options)
    }

    func testHubCurrentOptions_whenClientBound_shouldReturnClientOptions() {
        // -- Arrange --
        let clientOptions = Options()
        SentrySDKInternal.setCurrentHub(TestHub(client: TestClient(options: clientOptions), andScope: nil))
        SentrySDK.setStart(with: Options())
        defer {
            SentrySDK.setStart(with: nil)
            SentrySDKInternal.setCurrentHub(nil)
        }

        // -- Act --
        let options = SentryDependencyContainer.sharedInstance().hub.currentOptions

        // -- Assert --
        XCTAssertIdentical(options, clientOptions)
    }

    func testDebuggerStatusProvider_whenUsingDefaultDependencies_shouldUseSysctlWrapper() {
        let container = SentryDependencyContainer.sharedInstance()

        XCTAssertIdentical(container.debuggerStatusProvider, container.sysctlWrapper)
    }

    func testActiveCrashReporterState_whenFirstAccessIsConcurrent_shouldReturnSameInstance() throws {
        // -- Arrange --
        SentryDependencyContainer.reset()
        let container = SentryDependencyContainer.sharedInstance()
        let wrappers = SentryMutex<[SentryCrashReporterState]>([])

        // -- Act --
        DispatchQueue.concurrentPerform(iterations: 16) { _ in
            let wrapper = container.activeCrashReporterState
            wrappers.withLock { $0.append(wrapper) }
        }

        // -- Assert --
        let results = wrappers.withLock { $0 }
        let expected = try XCTUnwrap(results.first)
        XCTAssertEqual(results.count, 16)
        for wrapper in results {
            XCTAssertIdentical(wrapper, expected)
        }
        XCTAssertIdentical(container.activeCrashReporterState, expected)
    }

    func testKSCrashQuery_whenFirstAccessIsConcurrent_shouldReturnSameInstance() {
        // -- Arrange --
        let accessCount = 16
        let accessQueue = DispatchQueue(
            label: "SentryDependencyContainerTests.kscrashQuery",
            attributes: .concurrent
        )
        let ready = expectation(description: "All crash reporter accesses are ready")
        ready.expectedFulfillmentCount = accessCount
        ready.assertForOverFulfill = true
        let finished = expectation(description: "All crash reporter accesses finished")
        finished.expectedFulfillmentCount = accessCount
        finished.assertForOverFulfill = true
        let start = DispatchSemaphore(value: 0)
        let reporters = SentryMutex<[SentryKSCrash.Query]>([])

        SentryDependencyContainer.reset()
        let container = SentryDependencyContainer.sharedInstance()

        for _ in 0..<accessCount {
            accessQueue.async {
                ready.fulfill()
                start.wait()

                // -- Act --
                let reporter = container.kscrashQuery
                reporters.withLock { $0.append(reporter) }
                finished.fulfill()
            }
        }

        wait(for: [ready], timeout: 5)
        for _ in 0..<accessCount {
            start.signal()
        }
        wait(for: [finished], timeout: 10)

        // -- Assert --
        let reporterIdentities = reporters.withLock { reporters in
            Set(reporters.map { ObjectIdentifier($0) })
        }
        XCTAssertEqual(reporterIdentities.count, 1)
    }

    /**
     * This test helps to find threading issues. If you run it once it detects obvious threading issues. Some rare edge cases
     * only happen if you run this 1000 times in a row or increase the test iterations to 100k.
     * While this testing scenario is atypical for production, we heavily call reset in our tests and saw crashes and problems
     * related to that. Therefore, it makes sense to ensure thread safety.
     */
    func testThreadSafety_ResetAndAccessProperties() {

        let options = Options()
        options.dsn = SentryDependencyContainerTests.dsn
        SentrySDK.setStart(with: options)

        let iterations = 100

        let queue = DispatchQueue(label: "SentryDependencyContainerTests", qos: .userInteractive, attributes: [.concurrent, .initiallyInactive])
        let expectation = expectation(description: "testThreadSafety_ResetAndAccessProperties")
        expectation.expectedFulfillmentCount = iterations

        for _ in 0..<iterations {

            queue.async {

                for _ in 0...10 {
                    // This is a quite unrealistic scenario, but it helps to find threading issues.
                    SentryDependencyContainer.reset()
                }

                for _ in 0...10 {
                    // Init Dependencies
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().dispatchQueueWrapper)
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().random)
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().threadWrapper)
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().binaryImageCache)
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().dateProvider)
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().notificationCenterWrapper)
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().extraContextProvider)
#if os(iOS) && !targetEnvironment(macCatalyst) && !SENTRY_NO_UI_FRAMEWORK
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().hingeObserver)
#endif // os(iOS) && !targetEnvironment(macCatalyst) && !SENTRY_NO_UI_FRAMEWORK
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().memoryMetricsProvider)
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().scopeContextEnricher)
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().processInfoWrapper)
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().activeCrashReporterState)
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().sysctlWrapper)
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().debuggerStatusProvider)
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().applicationStateProvider)
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().rateLimits)
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().reachability)

#if os(iOS) || os(tvOS)
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().uiDeviceWrapper)
#endif // os(iOS) || os(tvOS)

                    // Lazy Dependencies
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().fileManager)
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().appStateManager)
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().threadInspector)
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().fileIOTracker)
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().kscrashQuery)
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().scopePersistentStore)
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().debugImageProvider)

                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().dispatchFactory)
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().timerFactory)

#if os(iOS) || os(tvOS)
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().swizzleWrapper)
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().framesTracker)
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().screenshotSource)
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().viewHierarchyProvider)

                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().uiViewControllerPerformanceTracker)
#endif // os(iOS) || os(tvOS)

#if os(iOS) || os(tvOS)
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().watchdogTerminationAttributesProcessor)
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().getWatchdogTerminationBreadcrumbProcessor(options))
#endif

                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().globalEventProcessor)
                    XCTAssertNotNil(SentryDependencyContainer.sharedInstance().eventContextEnricher)
                }

                expectation.fulfill()
            }
        }

        queue.activate()

        wait(for: [expectation], timeout: 10)
    }

    func testScopeContextStore_shouldReturnSameInstance() throws {
        // -- Arrange --
        let options = Options()
        options.dsn = SentryDependencyContainerTests.dsn
        SentrySDK.setStart(with: options)

        let container = SentryDependencyContainer.sharedInstance()

        // -- Act --
        let scopePersistentStore1 = container.scopePersistentStore
        let scopePersistentStore2 = container.scopePersistentStore

        // -- Assert --
        XCTAssertIdentical(scopePersistentStore1, scopePersistentStore2)
    }

    func testSentryWatchdogTerminationAttributesProcessor_shouldReturnSameInstance() throws {
#if os(iOS) || os(tvOS)
        // -- Arrange --
        let options = Options()
        options.dsn = SentryDependencyContainerTests.dsn
        SentrySDK.setStart(with: options)

        let container = SentryDependencyContainer.sharedInstance()

        // -- Act --
        let processor1 = container.watchdogTerminationAttributesProcessor
        let processor2 = container.watchdogTerminationAttributesProcessor

        // -- Assert --
        XCTAssertIdentical(processor1, processor2)
#else
        throw XCTSkip("This test is only applicable for iOS, tvOS, and macOS platforms.")
#endif
    }

    func testGetWatchdogTerminationBreadcrumbProcessor_shouldReturnSameInstance() throws {
#if os(iOS) || os(tvOS)
        // -- Arrange --
        let options = Options()
        options.dsn = SentryDependencyContainerTests.dsn
        SentrySDK.setStart(with: options)

        let container = SentryDependencyContainer.sharedInstance()

        // -- Act --
        let processor1 = try XCTUnwrap(container.getWatchdogTerminationBreadcrumbProcessor(options) as? SentryDefaultWatchdogTerminationBreadcrumbProcessor)
        let processor2 = try XCTUnwrap(container.getWatchdogTerminationBreadcrumbProcessor(options) as? SentryDefaultWatchdogTerminationBreadcrumbProcessor)

        // -- Assert --
        XCTAssertIdentical(processor1, processor2)
#else
        throw XCTSkip("This test is only applicable for iOS and tvOS platforms.")
#endif
    }

    func testGetWatchdogTerminationBreadcrumbProcessor_shouldUseUtilityQueue() throws {
#if os(iOS) || os(tvOS)
        // -- Arrange --
        let options = Options()
        options.dsn = SentryDependencyContainerTests.dsn
        SentrySDK.setStart(with: options)

        let container = SentryDependencyContainer.sharedInstance()
        let dispatchFactory = TestDispatchFactory()
        container.dispatchFactory = dispatchFactory

        // -- Act --
        XCTAssertNotNil(container.getWatchdogTerminationBreadcrumbProcessor(options))

        // -- Assert --
        let dispatchFactoryInvocation = try XCTUnwrap(dispatchFactory.createUtilityQueueInvocations.first)
        XCTAssertEqual(dispatchFactoryInvocation.name, "io.sentry.watchdog-termination-tracking.breadcrumbs-processor")
        XCTAssertEqual(dispatchFactoryInvocation.relativePriority, 0)
#else
        throw XCTSkip("This test is only applicable for iOS and tvOS platforms.")
#endif
    }

    func testSentryWatchdogTerminationAttributesProcessor_shouldUseLowPriorityQueue() throws {
#if os(iOS) || os(tvOS)
        // -- Arrange --
        let options = Options()
        options.dsn = SentryDependencyContainerTests.dsn
        SentrySDK.setStart(with: options)

        let container = SentryDependencyContainer.sharedInstance()
        let dispatchFactory = TestDispatchFactory()
        container.dispatchFactory = dispatchFactory

        // -- Act --
        // Accessing the processor will trigger the creation of a new instance
        let _ = container.watchdogTerminationAttributesProcessor

        // -- Assert --
        let dispatchFactoryInvocation = try XCTUnwrap(dispatchFactory.createUtilityQueueInvocations.first)
        XCTAssertEqual(dispatchFactoryInvocation.name, "io.sentry.watchdog-termination-tracking.fields-processor")
        XCTAssertEqual(dispatchFactoryInvocation.relativePriority, 0)
#else
        throw XCTSkip("This test is only applicable for iOS, tvOS, and macOS platforms.")
#endif
    }

    func testGetSessionTrackerWithOptions_shouldReturnNewInstancePerCall() throws {
        // -- Arrange --
        let options1 = Options()
        options1.dsn = SentryDependencyContainerTests.dsn
        options1.sessionTrackingIntervalMillis = 10_000
        
        let options2 = Options()
        options2.dsn = SentryDependencyContainerTests.dsn
        options2.sessionTrackingIntervalMillis = 5_000
        
        SentrySDK.setStart(with: options1)
        
        let container = SentryDependencyContainer.sharedInstance()

        // -- Act --
        let tracker1 = container.getSessionTracker(with: options1)
        let tracker2 = container.getSessionTracker(with: options2)

        // -- Assert --
        XCTAssertNotIdentical(tracker1, tracker2)
    }

    func testGetSessionTrackerWithOptions_shouldUseParameters() throws {
        // -- Arrange --
        let options1 = Options()
        options1.dsn = SentryDependencyContainerTests.dsn
        options1.sessionTrackingIntervalMillis = 10_000
        options1.environment = "test1"
        
        let options2 = Options()
        options2.dsn = SentryDependencyContainerTests.dsn
        options2.sessionTrackingIntervalMillis = 5_000
        options2.environment = "test2"
        
        SentrySDK.setStart(with: options1)
        
        let container = SentryDependencyContainer.sharedInstance()

        // -- Act --
        let tracker1 = container.getSessionTracker(with: options1)
        let tracker2 = container.getSessionTracker(with: options2)

        // -- Assert --
        // This assertion relies on internal implementation details of the tracker.
        // It is best practice not to rely on internal implementation details.
        // There is no other way to test this, because the options property is internal.
        XCTAssertEqual(tracker1.options.sessionTrackingIntervalMillis, 10_000)
        XCTAssertEqual(tracker2.options.sessionTrackingIntervalMillis, 5_000)
        XCTAssertEqual(tracker1.options.environment, "test1")
        XCTAssertEqual(tracker2.options.environment, "test2")
    }

    func testGetSessionTrackerWithOptions_shouldUseDependenciesFromContainer() throws {
        // -- Arrange --
        let options = Options()
        options.dsn = SentryDependencyContainerTests.dsn
        SentrySDK.setStart(with: options)

        let container = SentryDependencyContainer.sharedInstance()

        // -- Act --
        let tracker = container.getSessionTracker(with: options)

        // -- Assert --
        // Verify that the tracker uses the dependencies from the container

        XCTAssertIdentical(tracker.application, container.application())
        XCTAssertIdentical(tracker.dateProvider, container.dateProvider)
        XCTAssertIdentical(tracker.notificationCenter, container.notificationCenterWrapper)
    }

    func testEventContextEnricher_shouldReturnSameInstance() throws {
        // -- Arrange --
        let options = Options()
        options.dsn = SentryDependencyContainerTests.dsn
        SentrySDK.setStart(with: options)

        let container = SentryDependencyContainer.sharedInstance()

        // -- Act --
        let enricher1 = container.eventContextEnricher
        let enricher2 = container.eventContextEnricher

        // -- Assert --
        XCTAssertIdentical(enricher1, enricher2)
    }

    func testScopeContextEnricherReturnsSameInstance() {
        let container = SentryDependencyContainer.sharedInstance()
        XCTAssertIdentical(
            container.scopeContextEnricher as AnyObject,
            container.scopeContextEnricher as AnyObject
        )
    }

    func testMemoryMetricsProviderReturnsSameInstance() {
        let container = SentryDependencyContainer.sharedInstance()
        XCTAssertIdentical(
            container.memoryMetricsProvider as AnyObject,
            container.memoryMetricsProvider as AnyObject
        )
    }

    func testEventContextEnricher_shouldBeInitialized() throws {
        // -- Arrange --
        let options = Options()
        options.dsn = SentryDependencyContainerTests.dsn
        SentrySDK.setStart(with: options)

        let container = SentryDependencyContainer.sharedInstance()

        // -- Act --
        let enricher = container.eventContextEnricher

        // -- Assert --
        XCTAssertNotNil(enricher)
        XCTAssertTrue(enricher is SentryDefaultEventContextEnricher)
    }
}
