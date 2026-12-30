@_spi(Private) import SentryTestUtils
#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import _SentryPrivate
import XCTest

#if !(os(watchOS) || os(tvOS) || os(visionOS))

class SentryInternalProfilingApiTests: XCTestCase {

    private let mockDateProvider = TestCurrentDateProvider()
    private lazy var sut = SentryInternalProfilingApi(
        dependencies: MockProfilingDependencies(dateProvider: mockDateProvider)
    )

    func testFlutterMode_whenSDKCloses_shouldRestoreDefault() {
        // -- Arrange --
        SentrySDK.internal.profiling.flutterMode = true
        XCTAssertTrue(sut.flutterMode)

        // -- Act --
        SentrySDK.close()

        // -- Assert --
        XCTAssertFalse(sut.flutterMode)
    }

    func testStart_whenModeChangesDuringPendingStop_shouldApplyOnlyToNewSamplers() throws {
        if sentry_threadSanitizerIsPresent() {
            throw XCTSkip("Native profiling is disabled under Thread Sanitizer.")
        }
        for initialMode in [false, true] {
            // -- Arrange --
            defer {
                SentryContinuousProfiler.stopTimerAndCleanup()
                sut.flutterMode = false
            }
            sut.flutterMode = initialMode
            SentryContinuousProfiler.start()
            let original = try XCTUnwrap(SentryContinuousProfiler.profiler())
            SentryContinuousProfiler.stop()

            // -- Act --
            sut.flutterMode = !initialMode
            SentryContinuousProfiler.start()

            // -- Assert --
            XCTAssertTrue(original === SentryContinuousProfiler.profiler())
            XCTAssertEqual(original.usesFlutterMode, initialMode)

            // -- Act --
            SentryContinuousProfiler.stopTimerAndCleanup()
            SentryContinuousProfiler.start()

            // -- Assert --
            let next = try XCTUnwrap(SentryContinuousProfiler.profiler())
            XCTAssertFalse(original === next)
            XCTAssertEqual(next.usesFlutterMode, !initialMode)
        }
    }

    func testConfigureLaunchProfilingForNextLaunch_whenCalledFromObjC_shouldKeepOriginalSelector() {
        // -- Arrange --
        let selector = NSSelectorFromString("configureLaunchProfilingForNextLaunchWithOptions:")

        // -- Act & Assert --
        XCTAssertTrue(SentryLaunchProfiling.responds(to: selector))
    }

    func testLaunchProfiling_whenSDKStarts_shouldPersistFlutterModeBeforeAsyncSetup() throws {
        if sentry_threadSanitizerIsPresent() {
            throw XCTSkip("Native profiling is disabled under Thread Sanitizer.")
        }
        // -- Arrange --
        let oldDebug = SentrySDKLog.isDebug
        let oldLevel = SentrySDKLog.diagnosticLevel
        let queue = TestSentryDispatchQueueWrapper()
        SentryDependencyContainer.sharedInstance().dispatchQueueWrapper = queue
        queue.blockBeforeMainBlock = { false }
        defer {
            queue.blockBeforeMainBlock = { true }
            SentryContinuousProfiler.stopTimerAndCleanup()
            SentryLaunchProfiling.stopAndDiscardLaunchProfileTracer(hub: nil)
            removeAppLaunchProfilingConfigFile()
            SentrySDK.close()
            SentrySDKLogSupport.configure(oldDebug, diagnosticLevel: oldLevel)
        }
        let options = Options.noIntegrations()
        options.dsn = TestConstants.dsnForTestCase(type: Self.self)
        options.configureProfiling = {
            $0.lifecycle = .manual
            $0.profileAppStarts = true
            $0.sessionSampleRate = 1
        }

        // -- Act --
        sut.flutterMode = true
        SentrySDK.start(options: options)
        sut.flutterMode = false
        queue.blockBeforeMainBlock = { true }
        try XCTUnwrap(queue.blockOnMainInvocations.last)()
        SentryLaunchProfiling.startLaunchProfileWithoutDeduplication()

        // -- Assert --
        let profiler = try XCTUnwrap(SentryContinuousProfiler.profiler())
        XCTAssertTrue(profiler.usesFlutterMode)
        XCTAssertFalse(sut.flutterMode, "Last launch's mode only applies to the launch sampler.")
    }

    // MARK: - currentProfilerId

    func testCurrentProfilerId_whenProfilerIsRunning_shouldReturnItsWireIdentifier() throws {
        if sentry_threadSanitizerIsPresent() {
            throw XCTSkip("Native profiling is disabled when Thread Sanitizer is attached.")
        }
        // -- Arrange --
        SentryContinuousProfiler.start()
        defer { SentryContinuousProfiler.stopTimerAndCleanup() }
        let profilerId = try XCTUnwrap(SentryContinuousProfiler.currentProfilerID())

        // -- Act --
        let currentProfilerId = sut.currentProfilerId

        // -- Assert --
        XCTAssertEqual(currentProfilerId, profilerId.stringValue)
    }

    // MARK: - start

    func testStart_whenDateProviderIsInjected_shouldReturnItsSystemTime() {
        // -- Arrange --
        mockDateProvider.advanceBy(nanoseconds: 123_456)
        let traceId = SentryId()
        defer { sut.discard(for: traceId) }

        // -- Act --
        let startTime = sut.start(for: traceId)

        // -- Assert --
        XCTAssertEqual(startTime, 123_456)
    }

    func testStart_withoutSDK_shouldReturnNonZero() {
        // Profiler uses kernel APIs and can start without the SDK.
        mockDateProvider.advanceBy(nanoseconds: 123_456)
        let traceId = SentryId()
        let startTime = sut.start(for: traceId)
        XCTAssertGreaterThan(startTime, 0)
        sut.discard(for: traceId)
    }

    func testStart_withoutSDK_multipleCalls_shouldReturnCurrentSystemTime() {
        // -- Arrange --
        mockDateProvider.advanceBy(nanoseconds: 123_456)
        let traceA = SentryId()
        let traceB = SentryId()
        defer {
            sut.discard(for: traceA)
            sut.discard(for: traceB)
        }

        // -- Act --
        let startA = sut.start(for: traceA)
        mockDateProvider.advanceBy(nanoseconds: 654_321)
        let startB = sut.start(for: traceB)

        // -- Assert --
        XCTAssertEqual(startA, 123_456)
        XCTAssertEqual(startB, 777_777)
    }

    // MARK: - collect

    func testCollect_withoutStart_shouldReturnNil() {
        let result = sut.collect(between: 0, and: 1, for: SentryId())
        XCTAssertNil(result)
    }

    func testCollect_withoutSDK_shouldReturnNil() {
        let traceId = SentryId()
        _ = sut.start(for: traceId)
        let result = sut.collect(between: 0, and: 1_000_000, for: traceId)
        XCTAssertNil(result)
    }

    func testCollect_withUnknownTraceId_shouldReturnNil() {
        let result = sut.collect(between: 0, and: 1_000_000, for: SentryId())
        XCTAssertNil(result)
    }

    // MARK: - discard

    func testDiscard_withoutStart_shouldNotCrash() {
        sut.discard(for: SentryId())
    }

    func testDiscard_withoutSDK_shouldNotCrash() {
        let traceId = SentryId()
        _ = sut.start(for: traceId)
        sut.discard(for: traceId)
    }

    func testDiscard_withUnknownTraceId_shouldNotCrash() {
        sut.discard(for: SentryId())
    }
}

private struct MockProfilingDependencies: DateProviderProvider {
    var dateProvider: SentryCurrentDateProvider
}

#endif
