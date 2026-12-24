@_spi(Private) import SentryTestUtils
@_spi(Private) @testable import Sentry
import _SentryPrivate
import SentryProfiling
import XCTest

#if !os(tvOS) && !os(watchOS) && !os(visionOS)
private final class BlockingMetricProfiler: SentryMetricProfiler {
    let recordMetricsStarted = DispatchSemaphore(value: 0)
    let continueRecordingMetrics = DispatchSemaphore(value: 0)

    override func recordMetrics() {
        recordMetricsStarted.signal()
        continueRecordingMetrics.wait()
    }
}
#endif

class SentryInternalApiTests: XCTestCase {

    override func tearDown() {
        super.tearDown()
        // swiftlint:disable:next avoid_clear_test_state - just disabled to allow adding the SwiftLint rule. Please double check if you can remove this when touching this.
        clearTestState()
    }

    override func setUp() {
        SentrySdkPackage.resetPackageManager()
        SentryExtraPackages.clear()
    }

    #if !os(tvOS) && !os(watchOS) && !os(visionOS)
    // CPU-constrained CI runners can delay the sampling thread beyond any fixed sleep, so wait for
    // the samples the serializer actually requires. A short polling interval avoids busy-spinning
    // and is used instead of XCTNSPredicateExpectation, which was observed to add about one second
    // to every profiling test before reevaluating its predicate.
    private func waitForProfilerSamples() -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        repeat {
            if let profiler = SentryTraceProfiler.getCurrentProfiler(),
               let profile = profiler.state.copyProfilingData()["profile"] as? [String: Any],
               let samples = profile["samples"] as? [Any],
               samples.count >= 2 {
                return true
            }
            Thread.sleep(forTimeInterval: 0.01)
        } while ProcessInfo.processInfo.systemUptime < deadline

        XCTFail("Profiler did not collect at least two samples")
        return false
    }
    #endif

    #if !os(tvOS) && !os(watchOS) && !os(visionOS)
    func testGetCurrentProfiler_whenProfilerLockHeld_shouldWaitForLock() throws {
        // -- Arrange --
        XCTAssertTrue(SentryTraceProfiler.start(withTracer: SentryProfilingId()))
        let profiler = try XCTUnwrap(SentryTraceProfiler.getCurrentProfiler())
        let blockingMetricProfiler = BlockingMetricProfiler(mode: .trace)
        profiler.metricProfiler = blockingMetricProfiler

        let getCurrentProfilerStarted = DispatchSemaphore(value: 0)
        let getCurrentProfilerFinished = DispatchSemaphore(value: 0)

        // -- Act --
        DispatchQueue.global().async {
            SentryTraceProfiler.recordMetrics()
        }
        XCTAssertEqual(blockingMetricProfiler.recordMetricsStarted.wait(timeout: .now() + 1), .success)

        DispatchQueue.global().async {
            getCurrentProfilerStarted.signal()
            _ = SentryTraceProfiler.getCurrentProfiler()
            getCurrentProfilerFinished.signal()
        }
        // Confirm the worker is scheduled before using a short timeout to detect lock blocking.
        // Otherwise, an unscheduled worker could make an unlocked getter appear blocked.
        XCTAssertEqual(getCurrentProfilerStarted.wait(timeout: .now() + 1), .success)

        let getCurrentProfilerWhileLocked = getCurrentProfilerFinished.wait(timeout: .now() + 0.1)
        blockingMetricProfiler.continueRecordingMetrics.signal()

        // -- Assert --
        XCTAssertEqual(getCurrentProfilerWhileLocked, .timedOut)
        // An early return consumes the semaphore signal and already fails the assertion above.
        // Only wait again when the getter was blocked to avoid a second misleading failure.
        if getCurrentProfilerWhileLocked == .timedOut {
            XCTAssertEqual(getCurrentProfilerFinished.wait(timeout: .now() + 1), .success)
        }
    }
    #endif

    func testStoreEnvelope() {
        let client = TestClient(options: Options())
        SentrySDKInternal.setCurrentHub(TestHub(client: client, andScope: nil))

        let envelope = TestConstants.envelope
        SentrySDK.internal.envelope.store(envelope)

        XCTAssertEqual(1, client?.storedEnvelopeInvocations.count)
        XCTAssertEqual(envelope, client?.storedEnvelopeInvocations.first)
    }
    
    func testStoreEnvelopeWithUndhandled_MarksSessionAsCrashedAndDoesNotStartNewSession() throws {
        let client = TestClient(options: Options())
        let hub = TestHub(client: client, andScope: nil)
        SentrySDKInternal.setCurrentHub(hub)
        hub.setTestSession()
        let sessionToBeCrashed = hub.session

        let envelope = getUnhandledExceptionEnvelope()
        SentrySDK.internal.envelope.store(envelope)
        
        let storedEnvelope = client?.storedEnvelopeInvocations.first
        let attachedSessionData = try XCTUnwrap(XCTUnwrap(storedEnvelope).items.last?.data)
        let attachedSession = try XCTUnwrap(try JSONSerialization.jsonObject(with: attachedSessionData) as? [String: Any])
        
        XCTAssertEqual(0, hub.startSessionInvocations)
        // Assert crashed session was attached to the envelope
        XCTAssertEqual(sessionToBeCrashed!.sessionId.uuidString, try XCTUnwrap(attachedSession["sid"] as? String))
        XCTAssertEqual("crashed", try XCTUnwrap(attachedSession["status"] as? String))
    }
    
    func testCaptureEnvelope() {
        let client = TestClient(options: Options())
        SentrySDKInternal.setCurrentHub(TestHub(client: client, andScope: nil))

        let envelope = TestConstants.envelope
        SentrySDK.internal.envelope.capture(envelope)

        XCTAssertEqual(1, client?.captureEnvelopeInvocations.count)
        XCTAssertEqual(envelope, client?.captureEnvelopeInvocations.first)
    }
    
    func testCaptureEnvelopeWithUndhandled_MarksSessionAsCrashedAndStartsNewSession() throws {
        let client = TestClient(options: Options())
        let hub = TestHub(client: client, andScope: nil)
        SentrySDKInternal.setCurrentHub(hub)
        hub.setTestSession()
        let sessionToBeCrashed = hub.session

        let envelope = getUnhandledExceptionEnvelope()
        SentrySDK.internal.envelope.capture(envelope)

        let capturedEnvelope = client?.captureEnvelopeInvocations.first
        let attachedSessionData = try XCTUnwrap(XCTUnwrap(capturedEnvelope).items.last?.data)
        let attachedSession = try XCTUnwrap(try JSONSerialization.jsonObject(with: attachedSessionData) as? [String: Any])
        
        // Assert new session was started
        XCTAssertEqual(1, hub.startSessionInvocations)
        // Assert crashed session was attached to the envelope
        XCTAssertEqual(sessionToBeCrashed!.sessionId.uuidString, try XCTUnwrap(attachedSession["sid"] as? String))
        XCTAssertEqual("crashed", try XCTUnwrap(attachedSession["status"] as? String))
    }

    func testSetSdkName() {
        let originalName = SentrySDK.internal.sdk.name
        let name = "Some SDK name"
        let originalVersion = SentryMeta.versionString
        XCTAssertNotEqual(originalVersion, "")

        SentrySDK.internal.sdk.name = name
        XCTAssertEqual(SentryMeta.sdkName, name)
        XCTAssertEqual(SentryMeta.versionString, originalVersion)
        XCTAssertEqual(SentrySDK.internal.sdk.name, name)
        XCTAssertEqual(SentrySDK.internal.sdk.versionString, originalVersion)

        SentrySDK.internal.sdk.name = originalName
        XCTAssertEqual(SentryMeta.sdkName, originalName)
        XCTAssertEqual(SentryMeta.versionString, originalVersion)
        XCTAssertEqual(SentrySDK.internal.sdk.name, originalName)
        XCTAssertEqual(SentrySDK.internal.sdk.versionString, originalVersion)
    }

    func testSetSdkNameAndVersion() {
        let originalName = SentrySDK.internal.sdk.name
        let originalVersion = SentrySDK.internal.sdk.versionString
        let name = "Some SDK name"
        let version = "1.2.3.4"

        SentrySDK.internal.sdk.setName(name, version: version)
        XCTAssertEqual(SentryMeta.sdkName, name)
        XCTAssertEqual(SentryMeta.versionString, version)
        XCTAssertEqual(SentrySDK.internal.sdk.name, name)
        XCTAssertEqual(SentrySDK.internal.sdk.versionString, version)

        SentrySDK.internal.sdk.setName(originalName, version: originalVersion)
        XCTAssertEqual(SentryMeta.sdkName, originalName)
        XCTAssertEqual(SentryMeta.versionString, originalVersion)
        XCTAssertEqual(SentrySDK.internal.sdk.name, originalName)
        XCTAssertEqual(SentrySDK.internal.sdk.versionString, originalVersion)

    }

    func testEnvelopeWithData() throws {
        let itemData = Data("{}\n{\"length\":0,\"type\":\"attachment\"}\n".utf8)
        XCTAssertNotNil(SentrySDK.internal.envelope.deserialize(from: itemData))
    }
    
    func testEnvelopeWithDataLengthGtZero() throws {
        let itemData = Data("{}\n{\"length\":1,\"type\":\"attachment\"}\n".utf8)
        XCTAssertNil(SentrySDK.internal.envelope.deserialize(from: itemData))
    }

    #if canImport(UIKit) && !os(watchOS)
    func testGetAppStartMeasurement() {
        let appStartMeasurement = TestData.getAppStartMeasurement(type: .warm, runtimeInitSystemTimestamp: 1)
        SentrySDKInternal.setAppStartMeasurement(appStartMeasurement)

        XCTAssertEqual(appStartMeasurement, SentrySDK.internal.appStart.measurement)

        SentrySDKInternal.setAppStartMeasurement(nil)
        XCTAssertNil(SentrySDK.internal.appStart.measurement)
    }

    func testMeasurementWithSpans_whenNotPreWarmed_shouldIncludePreMainSpans() throws {
        // -- Arrange --
        SentrySDKInternal.setAppStartMeasurement(
            TestData.getAppStartMeasurement(
                type: .cold,
                appStartTimestamp: Date(timeIntervalSince1970: 1),
                runtimeInitSystemTimestamp: 1,
                preWarmed: false,
                moduleInitializationTimestamp: Date(timeIntervalSince1970: 3),
                runtimeInitTimestamp: Date(timeIntervalSince1970: 2),
                sdkStartTimestamp: Date(timeIntervalSince1970: 4))
        )

        // -- Act --
        let actualAppStartMeasurement = try XCTUnwrap(SentrySDK.internal.appStart.measurementWithSpans)

        // -- Assert --
        XCTAssertEqual(try XCTUnwrap(actualAppStartMeasurement["type"] as? String), "cold")
        XCTAssertEqual(try XCTUnwrap(actualAppStartMeasurement["is_pre_warmed"] as? Int), 0)

        let spans = try XCTUnwrap(actualAppStartMeasurement["spans"] as? [NSDictionary])
        XCTAssertEqual(spans.count, 3)

        let span0 = try XCTUnwrap(spans.element(at: 0))
        XCTAssertEqual(span0["description"] as? String, "Pre Runtime Init")
        XCTAssertEqual(span0["start_timestamp_ms"] as? NSNumber, 1_000)
        XCTAssertEqual(span0["end_timestamp_ms"] as? NSNumber, 2_000)

        let span1 = try XCTUnwrap(spans.element(at: 1))
        XCTAssertEqual(span1["description"] as? String, "Runtime init to Pre Main initializers")
        XCTAssertEqual(span1["start_timestamp_ms"] as? NSNumber, 2_000)
        XCTAssertEqual(span1["end_timestamp_ms"] as? NSNumber, 3_000)

        let span2 = try XCTUnwrap(spans.element(at: 2))
        XCTAssertEqual(span2["description"] as? String, "UIKit init")
        XCTAssertEqual(span2["start_timestamp_ms"] as? NSNumber, 3_000)
        XCTAssertEqual(span2["end_timestamp_ms"] as? NSNumber, 4_000)
    }

    func testMeasurementWithSpans_whenPreWarmed_shouldOnlyIncludeUIKitInitSpan() throws {
        // -- Arrange --
        // Prewarmed app starts begin at module initialization, after runtime init.
        SentrySDKInternal.setAppStartMeasurement(
            TestData.getAppStartMeasurement(
                type: .warm,
                appStartTimestamp: Date(timeIntervalSince1970: 3),
                runtimeInitSystemTimestamp: 1,
                preWarmed: true,
                moduleInitializationTimestamp: Date(timeIntervalSince1970: 3),
                runtimeInitTimestamp: Date(timeIntervalSince1970: 2),
                sdkStartTimestamp: Date(timeIntervalSince1970: 4))
        )

        // -- Act --
        let actualAppStartMeasurement = try XCTUnwrap(SentrySDK.internal.appStart.measurementWithSpans)

        // -- Assert --
        XCTAssertEqual(try XCTUnwrap(actualAppStartMeasurement["type"] as? String), "warm")
        XCTAssertEqual(try XCTUnwrap(actualAppStartMeasurement["is_pre_warmed"] as? Int), 1)

        let spans = try XCTUnwrap(actualAppStartMeasurement["spans"] as? [NSDictionary])
        XCTAssertEqual(spans.count, 1)

        let span = try XCTUnwrap(spans.first)
        XCTAssertEqual(span["description"] as? String, "UIKit init")
        XCTAssertEqual(span["start_timestamp_ms"] as? NSNumber, 3_000)
        XCTAssertEqual(span["end_timestamp_ms"] as? NSNumber, 4_000)
    }

    func testGetAppStartMeasurementWithSpansReturnsTimestampsInMs() throws {
        SentrySDKInternal.setAppStartMeasurement(
            TestData.getAppStartMeasurement(
                type: .cold,
                appStartTimestamp: Date(timeIntervalSince1970: 5),
                runtimeInitSystemTimestamp: 1,
                preWarmed: true,
                moduleInitializationTimestamp: Date(timeIntervalSince1970: 20),
                runtimeInitTimestamp: Date(timeIntervalSince1970: 15),
                sdkStartTimestamp: Date(timeIntervalSince1970: 10))
        )

        let actualAppStartMeasurement = try XCTUnwrap(SentrySDK.internal.appStart.measurementWithSpans)
            
        XCTAssertTrue(actualAppStartMeasurement["app_start_timestamp_ms"] is NSNumber)
        XCTAssertTrue(actualAppStartMeasurement["runtime_init_timestamp_ms"] is NSNumber)
        XCTAssertTrue(actualAppStartMeasurement["module_initialization_timestamp_ms"] is NSNumber)
        XCTAssertTrue(actualAppStartMeasurement["sdk_start_timestamp_ms"] is NSNumber)
        
        XCTAssertEqual(try XCTUnwrap(actualAppStartMeasurement["app_start_timestamp_ms"] as? NSNumber), 5_000)
        XCTAssertEqual(try XCTUnwrap(actualAppStartMeasurement["runtime_init_timestamp_ms"] as? NSNumber), 15_000)
        XCTAssertEqual(try XCTUnwrap(actualAppStartMeasurement["module_initialization_timestamp_ms"] as? NSNumber), 20_000)
        XCTAssertEqual(try XCTUnwrap(actualAppStartMeasurement["sdk_start_timestamp_ms"] as? NSNumber), 10_000)
    }
    #endif

    func testGetInstallationId() throws {
        let options = SentrySDK.internal.options
        XCTAssertEqual(SentryInstallation.id(withCacheDirectoryPath: options.cacheDirectoryPath), SentrySDK.internal.sdk.installationID)
    }

    func testSendAppStartMeasurement() {
        XCTAssertFalse(SentrySDK.internal.appStart.hybridSDKMode)

        SentrySDK.internal.appStart.hybridSDKMode = true
        XCTAssertTrue(SentrySDK.internal.appStart.hybridSDKMode)
    }

    func testOptions() {
        let options = Options()
        options.dsn = TestConstants.dsnAsString(username: "SentryFramesTrackingIntegrationTests")
        let client = TestClient(options: options)
        SentrySDKInternal.setCurrentHub(TestHub(client: client, andScope: nil))

        XCTAssertEqual(SentrySDK.internal.options, options)
    }

    func testDefaultOptions() throws {
        XCTAssertNotNil(SentrySDK.internal.options)
        let defaultOptions = SentrySDK.internal.options
        XCTAssertNil(defaultOptions.dsn)
        XCTAssertEqual(defaultOptions.enabled, true)
    }

    #if !os(tvOS) && !os(watchOS) && !os(visionOS)
    /**
      * Smoke Tests profiling via SentrySDK.internal.profiling. Actual profiling unit tests are done elsewhere.
     */
    func testProfilingStartAndCollect() throws {
        let image = DebugImage()
        image.imageAddress = "0x0000000105705000"
        image.imageVmAddress = "0x0000000105705000"
        image.codeFile = "codeFile"
        image.debugID = "debugID"
        image.imageSize = 100
        image.type = "macho"
        
        let debugImageProvider = TestDebugImageProvider()
        debugImageProvider.debugImages = [image]
        SentryDependencyContainer.sharedInstance().debugImageProvider = debugImageProvider
        
        if sentry_threadSanitizerIsPresent() {
            throw XCTSkip("Profiler does not run if thread sanitizer is attached.")
        }
        let options = Options()
        options.dsn = TestConstants.dsnAsString(username: "SentryFramesTrackingIntegrationTests")
        let client = TestClient(options: options)
        SentrySDKInternal.setCurrentHub(TestHub(client: client, andScope: nil))

        let traceIdA = SentryId()

        let startTime = SentrySDK.internal.profiling.start(for: traceIdA)
        XCTAssertGreaterThan(startTime, 0)
        guard waitForProfilerSamples() else {
            return
        }
        let endTime = SentryDependencyContainer.sharedInstance().dateProvider.systemTime()
        let payload = SentrySDK.internal.profiling.collect(between: startTime, and: endTime, for: traceIdA)
        XCTAssertNotNil(payload)
        XCTAssertEqual(payload?["platform"] as? String, "cocoa")
        
        XCTAssertEqual(1, debugImageProvider.getDebugImagesFromCacheInvocations.count, "You must retrieve debug images from cache.")
        let debugMeta = try XCTUnwrap(payload?["debug_meta"] as? [String: Any])
        let images = try XCTUnwrap(debugMeta["images"] as? [[String: Any]])
        let debugImage = try XCTUnwrap(images.first)
        XCTAssertEqual(debugImage["image_addr"] as? String, image.imageAddress)
        XCTAssertEqual(debugImage["image_vmaddr"] as? String, image.imageVmAddress)
        XCTAssertEqual(debugImage["code_file"] as? String, image.codeFile)
        XCTAssertEqual(debugImage["debug_id"] as? String, image.debugID)
        XCTAssertEqual(debugImage["image_size"] as? NSNumber, image.imageSize)
        XCTAssertEqual(debugImage["type"] as? String, image.type)
        
        XCTAssertNotNil(payload?["device"])
        XCTAssertNotNil(payload?["profile_id"])
        let profile = payload?["profile"] as? NSDictionary
        XCTAssertNotNil(profile?["thread_metadata"])
        XCTAssertNotNil(profile?["samples"])
        XCTAssertNotNil(profile?["stacks"])
        XCTAssertNotNil(profile?["frames"])
        let transactionInfo = payload?["transaction"] as? NSDictionary
        XCTAssertNotNil(transactionInfo)
        XCTAssertGreaterThan(try XCTUnwrap(transactionInfo?["active_thread_id"] as? Int64), 0)
    }

    func testProfilingDiscard() {
        let options = Options()
        options.dsn = TestConstants.dsnAsString(username: "SentryFramesTrackingIntegrationTests")
        let client = TestClient(options: options)
        SentrySDKInternal.setCurrentHub(TestHub(client: client, andScope: nil))

        let traceIdA = SentryId()

        let startTime = SentrySDK.internal.profiling.start(for: traceIdA)
        XCTAssertGreaterThan(startTime, 0)
        Thread.sleep(forTimeInterval: 0.2)
        SentrySDK.internal.profiling.discard(for: traceIdA)
        // how can we test that that this fails with an NCAssert failure?
        //        XCTAssertThrowsError(
        //            SentrySDK.internal.profiling.collect(
        //            between: startTime, and: startTime + 200_000_000, for: traceIdA)
        //        ) { error in
        //            XCTAssertTrue(error is NSException)
        //        }
    }
    #endif

    #if os(iOS) || os(tvOS)

    func testIsFramesTrackingRunning() {
        XCTAssertFalse(SentrySDK.internal.performance.isFramesTrackingRunning)
        SentryDependencyContainer.sharedInstance().framesTracker.start()
        XCTAssertTrue(SentrySDK.internal.performance.isFramesTrackingRunning)
    }

    func testGetFrames() {
        let tracker = SentryDependencyContainer.sharedInstance().framesTracker
        let displayLink = TestDisplayLinkWrapper()

        tracker.setDisplayLinkWrapper(displayLink)
        tracker.start()
        displayLink.call()

        let slow = 2
        let frozen = 1
        let normal = 100
        displayLink.renderFrames(slow, frozen, normal)

        let currentFrames = SentrySDK.internal.performance.currentScreenFrames
        XCTAssertEqual(UInt(slow + frozen + normal), currentFrames.total)
        XCTAssertEqual(UInt(frozen), currentFrames.frozen)
        XCTAssertEqual(UInt(slow), currentFrames.slow)
    }

    #endif

    #if canImport(UIKit)
    #if SENTRY_TARGET_REPLAY_SUPPORTED
    func testCaptureReplayShouldCallReplayIntegration() throws {
        guard #available(iOS 16.0, tvOS 16.0, *) else { return }

        let options = Options.noIntegrations()
        options.sessionReplay = .init(sessionSampleRate: 1.0)
        SentrySDKInternal.start(options: options)

        var didCallCaptureReplay = false
        let cls: AnyClass = SentrySessionReplayIntegration.self
        let originalSelector = #selector(SentrySessionReplayIntegration.captureReplay)
        guard
            let originalMethod = class_getInstanceMethod(cls, originalSelector)
        else {
            XCTFail("Expected SentrySessionReplayIntegration.captureReplay to exist")
            return
        }
        // Swizzle captureReplay
        let originalIMP = method_getImplementation(originalMethod)
        let block: @convention(block) (AnyObject) -> Void = { _ in
            didCallCaptureReplay = true
        }
        let newIMP = imp_implementationWithBlock(block)
        method_setImplementation(originalMethod, newIMP)      

        SentrySDK.internal.replay.capture()

        XCTAssertTrue(didCallCaptureReplay, "Expected SentrySessionReplayIntegration.captureReplay to be called")
        method_setImplementation(originalMethod, originalIMP)
    }

    func testGetReplayIdShouldBeNil() {
        XCTAssertNil(SentrySDK.internal.replay.replayId)
    }

    func testGetReplayIdShouldExist() {
        let client = TestClient(options: Options())
        let scope = Scope()
        scope.replayId = VALID_REPLAY_ID
        SentrySDKInternal.setCurrentHub(TestHub(client: client, andScope: scope))

        XCTAssertEqual(SentrySDK.internal.replay.replayId, VALID_REPLAY_ID)
    }

    func testAddReplayIgnoreClassesShouldNotFailWhenReplayIsAvailable() {
        let options = Options.noIntegrations()
        options.sessionReplay = .init()
        SentrySDKInternal.start(options: options)

        SentrySDK.internal.replay.addIgnoreClasses([UILabel.self])
    }

    func testAddReplayRedactShouldNotFailWhenReplayIsAvailable() {
        let options = Options()
        options.sessionReplay = .init()
        SentrySDKInternal.start(options: options)

        SentrySDK.internal.replay.addRedactClasses([UILabel.self])
    }

    func testAddIgnoreContainer() throws {
        class IgnoreContainer: UIView {}

        SentrySDK.start {
            $0.removeAllIntegrations()
            $0.sessionReplay = SentryReplayOptions(sessionSampleRate: 1, onErrorSampleRate: 1)
        }

        SentrySDK.internal.replay.setIgnoreContainerClass(IgnoreContainer.self)

        let replayIntegration = try getFirstIntegrationAsReplay()

        let redactBuilder = replayIntegration.viewPhotographer.getRedactBuilder()
        XCTAssertTrue(redactBuilder.isIgnoreContainerClassTestOnly(IgnoreContainer.self))
    }

    func testAddRedactContainer() throws {
        class RedactContainer: UIView {}

        SentrySDK.start {
            $0.removeAllIntegrations()
            $0.sessionReplay = SentryReplayOptions(sessionSampleRate: 1, onErrorSampleRate: 1)
        }

        SentrySDK.internal.replay.setRedactContainerClass(RedactContainer.self)

        let replayIntegration = try getFirstIntegrationAsReplay()

        let redactBuilder = replayIntegration.viewPhotographer.getRedactBuilder()
        XCTAssertTrue(redactBuilder.isRedactContainerClassTestOnly(RedactContainer.self))
    }

    private func getFirstIntegrationAsReplay() throws -> SentrySessionReplayIntegration {
        return try XCTUnwrap(SentrySDKInternal.currentHub().installedIntegrations().first as? SentrySessionReplayIntegration)
    }
    
    private let VALID_REPLAY_ID = "0eac7ab503354dd5819b03e263627a29"
    #endif // SENTRY_TARGET_REPLAY_SUPPORTED

    func testAddExtraSdkPackages() throws {
        SentrySDK.internal.sdk.addPackage(name: "package1", version: "version1")
        SentrySDK.internal.sdk.addPackage(name: "package2", version: "version2")

        // In swift the order is not guaranteed
        let packages = try SentrySdkInfo.global().packages.sorted { package1, package2 in
            try XCTUnwrap(package1["name"]) < XCTUnwrap(package2["name"])
        }
        let expected = [
            ["name": "package1", "version": "version1"],
            ["name": "package2", "version": "version2"]
        ]
        XCTAssertEqual(packages.count, expected.count)
        for (index, package) in packages.enumerated() {
            XCTAssertEqual(expected[index]["name"], package["name"])
            XCTAssertEqual(expected[index]["version"], package["version"])
        }
    }

    #endif
    
    private func getUnhandledExceptionEnvelope() -> SentryEnvelope {
        let event = Event()
        event.message = SentryMessage(formatted: "Test Event with unhandled exception")
        event.level = .error
        event.exceptions = [TestData.exception]
        event.exceptions?.first?.mechanism?.handled = false
        return SentryEnvelope(event: event)
    }
    
    func testSetTrace() {
        // -- Arrange --
        let traceId = SentryId()
        let spanId = SpanId()
        
        let scope = Scope()
        let client = TestClient(options: Options())
        let hub = TestHub(client: client, andScope: scope)
        SentrySDKInternal.setCurrentHub(hub)
        
        // -- Act --
        SentrySDK.internal.setTrace(traceId, spanId: spanId)
        
        // -- Assert --        
        XCTAssertEqual(scope.propagationContext.traceId, traceId)
        XCTAssertEqual(scope.propagationContext.spanId, spanId)
    }

    func testSetTrace_whenSamplingFieldsPassed_shouldSetThemOnPropagationContext() {
        // -- Arrange --
        let traceId = SentryId()
        let spanId = SpanId()

        let scope = Scope()
        let client = TestClient(options: Options())
        let hub = TestHub(client: client, andScope: scope)
        SentrySDKInternal.setCurrentHub(hub)

        // -- Act --
        SentrySDK.internal.setTrace(traceId, spanId: spanId, sampled: true, sampleRand: 0.25)

        // -- Assert --
        XCTAssertEqual(scope.propagationContext.traceId, traceId)
        XCTAssertEqual(scope.propagationContext.spanId, spanId)
        XCTAssertEqual(scope.propagationContext.sampled, true)
        XCTAssertEqual(scope.propagationContext.sampleRand, 0.25)
    }

    func testSetTrace_whenSamplingFieldsNil_shouldLeaveThemUnset() {
        // -- Arrange --
        let scope = Scope()
        let client = TestClient(options: Options())
        let hub = TestHub(client: client, andScope: scope)
        SentrySDKInternal.setCurrentHub(hub)

        // -- Act --
        SentrySDK.internal.setTrace(SentryId(), spanId: SpanId(), sampled: nil, sampleRand: nil)

        // -- Assert --
        XCTAssertNil(scope.propagationContext.sampled)
        XCTAssertNil(scope.propagationContext.sampleRand)
    }

    func testSetTrace_whenCalledWithoutSamplingFields_shouldClearPreviousSamplingFields() {
        // -- Arrange --
        let scope = Scope()
        let client = TestClient(options: Options())
        let hub = TestHub(client: client, andScope: scope)
        SentrySDKInternal.setCurrentHub(hub)
        SentrySDK.internal.setTrace(SentryId(), spanId: SpanId(), sampled: true, sampleRand: 0.25)

        // -- Act --
        SentrySDK.internal.setTrace(SentryId(), spanId: SpanId())

        // -- Assert --
        XCTAssertNil(scope.propagationContext.sampled)
        XCTAssertNil(scope.propagationContext.sampleRand)
    }
}
