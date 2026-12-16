@_spi(Private) import SentryTestUtils
@_spi(Private) @testable import Sentry
import _SentryPrivate
import XCTest

#if os(iOS) || os(macOS)
final class SentryLaunchProfilingTests: XCTestCase {
    private var fixture: Fixture!

    private final class Fixture {
        let options: Options
        let client: TestClient
        let hub: SentryHubInternal
        let currentDateProvider = TestCurrentDateProvider()
        let dispatchQueueWrapper = TestSentryDispatchQueueWrapper()

        init() throws {
            SentryDependencyContainer.sharedInstance().dateProvider = currentDateProvider
            SentryDependencyContainer.sharedInstance().dispatchQueueWrapper = dispatchQueueWrapper
            SentryDependencyContainer.sharedInstance().random = TestRandom(value: 0.5)

            options = Options()
            options.dsn = TestConstants.dsnForTestCase(type: SentryLaunchProfilingTests.self)
            options.tracesSampleRate = 1.0

            let fileManager = try TestFileManager(
                options: options,
                dateProvider: currentDateProvider,
                dispatchQueueWrapper: dispatchQueueWrapper
            )
            client = TestClient(options: options, fileManager: fileManager)
            hub = SentryHubInternal(client: client, andScope: Scope())
            hub.bindClient(client)
            SentrySDKInternal.setCurrentHub(hub)
        }
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        fixture = try Fixture()
    }

    override func tearDown() {
        super.tearDown()
        // swiftlint:disable:next avoid_clear_test_state - profiling globals are reset via clearTestState
        clearTestState()
    }

    func testProfilerConfigurationSnapshot_whenNormalSessionWithProfileAppStarts_shouldNotBeCorrelatedToTraces() {
        // -- Arrange --
        fixture.options.configureProfiling = {
            $0.profileAppStarts = true
            $0.sessionSampleRate = 1
            $0.lifecycle = .trace
        }
        sentry_configureContinuousProfiling(fixture.options)

        // -- Act --
        let snapshot = sentry_profilerConfigurationSnapshot()

        // -- Assert --
        XCTAssertFalse(snapshot.launchProfileCorrelatedToTraces.boolValue)
        XCTAssertFalse(snapshot.traceLaunchConfigured.boolValue)
        XCTAssertFalse(sentry_isLaunchProfileCorrelatedToTraces())
    }

    func testStopAndDiscardLaunchProfileTracer_whenActualLaunchProfile_shouldPreserveSessionDecisionAndProfileSubsequentRootTransaction() throws {
        // -- Arrange --
        fixture.options.configureProfiling = {
            $0.profileAppStarts = true
            $0.sessionSampleRate = 1
            $0.lifecycle = .trace
        }
        sentry_configureContinuousProfiling(fixture.options)
        SentryLaunchProfiling.configureLaunchProfilingForNextLaunch(fixture.options)
        SentryLaunchProfiling.startLaunchProfileWithoutDeduplication()

        let launchConfiguration = try XCTUnwrap(sentry_getProfileConfiguration())
        XCTAssertTrue(launchConfiguration.isProfilingThisLaunch)
        let originalDecision = try XCTUnwrap(launchConfiguration.profilerSessionSampleDecision as AnyObject?)

        // -- Act --
        SentryLaunchProfiling.stopAndDiscardLaunchProfileTracer(hub: fixture.hub)

        // -- Assert --
        let updatedConfiguration = try XCTUnwrap(sentry_getProfileConfiguration())
        XCTAssertFalse(updatedConfiguration.isProfilingThisLaunch)
        XCTAssertTrue(updatedConfiguration.profilerSessionSampleDecision as AnyObject === originalDecision)
        XCTAssertFalse(SentryLaunchProfiling.isTracingAppLaunch)
        XCTAssertNil(SentryLaunchProfiling.launchTracer)

        // -- Act --
        let context = TransactionContext(name: "subsequent-root", operation: "test", sampled: .yes, sampleRate: 1.0, sampleRand: 0.5)
        let tracer = try XCTUnwrap(fixture.hub.startTransaction(transactionContext: context) as? SentryTracer)
        defer { tracer.finish() }

        // -- Assert --
        XCTAssertNotNil(tracer.profilerReferenceID)
    }

    func testStopAndDiscardLaunchProfileTracer_whenUnsampledSessionDecision_shouldRemainUnsampled() throws {
        // -- Arrange --
        fixture.options.configureProfiling = {
            $0.profileAppStarts = true
            $0.sessionSampleRate = 1
            $0.lifecycle = .trace
        }
        sentry_configureContinuousProfiling(fixture.options)
        let profileOptions = try XCTUnwrap(fixture.options.profiling)
        let unsampledDecision = SentrySamplerDecision(decision: .no, forSampleRate: 0.0, withSampleRand: 0.9)
        let launchConfiguration = SentryProfileConfiguration(
            continuousProfilingV2WaitingForFullDisplay: false,
            samplerDecision: unsampledDecision,
            profileOptions: profileOptions
        )
        sentry_setProfileConfiguration(launchConfiguration)

        // -- Act --
        SentryLaunchProfiling.stopAndDiscardLaunchProfileTracer(hub: fixture.hub)

        // -- Assert --
        let updatedConfiguration = try XCTUnwrap(sentry_getProfileConfiguration())
        XCTAssertFalse(updatedConfiguration.isProfilingThisLaunch)
        XCTAssertTrue(updatedConfiguration.profilerSessionSampleDecision as AnyObject === unsampledDecision)
        let decision = try XCTUnwrap(updatedConfiguration.profilerSessionSampleDecision as? SentrySamplerDecision)
        XCTAssertEqual(decision.decision, .no)

        // -- Act --
        let context = TransactionContext(name: "subsequent-root", operation: "test", sampled: .yes, sampleRate: 1.0, sampleRand: 0.5)
        let tracer = try XCTUnwrap(fixture.hub.startTransaction(transactionContext: context) as? SentryTracer)
        defer { tracer.finish() }

        // -- Assert --
        XCTAssertNil(tracer.profilerReferenceID)
    }

    func testStopAndDiscardLaunchProfileTracer_whenLegacyProfiling_shouldClearConfiguration() throws {
        // -- Arrange --
        let profileOptions = SentryProfileOptions()
        profileOptions.lifecycle = .trace
        let decision = SentrySamplerDecision(decision: .yes, forSampleRate: 1.0, withSampleRand: 0.5)
        sentry_setProfileConfiguration(
            SentryProfileConfiguration(
                continuousProfilingV2WaitingForFullDisplay: false,
                samplerDecision: decision,
                profileOptions: profileOptions
            )
        )
        // Legacy profiling has no options.profiling on the current SDK options.
        XCTAssertNil(fixture.options.profiling)

        // -- Act --
        SentryLaunchProfiling.stopAndDiscardLaunchProfileTracer(hub: fixture.hub)

        // -- Assert --
        XCTAssertNil(sentry_getProfileConfiguration())
        XCTAssertFalse(SentryLaunchProfiling.isTracingAppLaunch)
        XCTAssertNil(SentryLaunchProfiling.launchTracer)
    }

    func testStopAndDiscardLaunchProfileTracer_whenManualLifecycle_shouldClearConfiguration() {
        // -- Arrange --
        fixture.options.configureProfiling = {
            $0.profileAppStarts = true
            $0.sessionSampleRate = 1
            $0.lifecycle = .manual
        }
        sentry_configureContinuousProfiling(fixture.options)
        SentryLaunchProfiling.configureLaunchProfilingForNextLaunch(fixture.options)
        SentryLaunchProfiling.startLaunchProfileWithoutDeduplication()

        // -- Act --
        SentryLaunchProfiling.stopAndDiscardLaunchProfileTracer(hub: fixture.hub)

        // -- Assert --
        XCTAssertNil(sentry_getProfileConfiguration())
        XCTAssertFalse(SentryLaunchProfiling.isTracingAppLaunch)
        XCTAssertNil(SentryLaunchProfiling.launchTracer)
    }
}
#endif // os(iOS) || os(macOS)
