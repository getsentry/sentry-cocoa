#if os(iOS) || os(tvOS)

@_spi(Private) import SentryTestUtils
#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import _SentryPrivate
import XCTest

class SentryWatchdogTerminationLogicTests: XCTestCase {
    
    private static let dsn = TestConstants.dsnForTestCase(type: SentryWatchdogTerminationLogicTests.self)
    
    private struct Fixture {
        let options: Options
        let crashReporterState = TestSentryCrashReporterState()
        let fileManager: SentryFileManager
        let sysctl: TestSysctl
        let dispatchQueue: TestSentryDispatchQueueWrapper
        
        init() throws {
            sysctl = TestSysctl()
            SentryDependencyContainer.sharedInstance().sysctlWrapper = sysctl
            
            options = Options()
            options.dsn = SentryWatchdogTerminationLogicTests.dsn
            options.enableWatchdogTerminationTracking = true
            options.releaseName = "1.0.0"
            
            dispatchQueue = TestSentryDispatchQueueWrapper()
            let dateProvider = TestCurrentDateProvider()
            fileManager = try XCTUnwrap(SentryFileManager(options: options, dateProvider: dateProvider, dispatchQueueWrapper: dispatchQueue))
        }
        
        func getSut(
            customCurrentAppState: SentryAppState? = nil,
            activeCrashReporterState: SentryCrashReporterState? = nil,
            isSimulatorBuild: Bool = false,
            appHangStore: SentryAppHangStore? = nil
        ) -> SentryWatchdogTerminationLogic {
            let dependencies = SentryDependencyContainer.sharedInstance()
            dependencies.fileManager = fileManager
            dependencies.sysctlWrapper = sysctl
            dependencies.dispatchQueueWrapper = dispatchQueue
            let appStateManager: SentryAppStateManager
            
            if let customState = customCurrentAppState {
                appStateManager = SentryAppStateManager(
                    releaseName: options.releaseName,
                    customBuildCurrentAppState: { customState },
                    dependencies: dependencies
                )
            } else {
                appStateManager = SentryAppStateManager(
                    releaseName: options.releaseName,
                    dependencies: dependencies
                )
            }
            
            return SentryWatchdogTerminationLogic(
                options: options,
                activeCrashReporterState: activeCrashReporterState ?? crashReporterState,
                isSimulatorBuild: isSimulatorBuild,
                appStateManager: appStateManager,
                appHangStore: appHangStore
            )
        }
        
        func createAppState(
            releaseName: String? = "1.0.0",
            osVersion: String = "17.0",
            vendorId: String? = TestData.someUUID,
            isDebugging: Bool = false,
            isActive: Bool = true,
            wasTerminated: Bool = false,
            isSDKRunning: Bool = true,
            runId: SentryCurrentRun.ID? = nil
        ) -> SentryAppState {
            let appState = SentryAppState(
                releaseName: releaseName,
                osVersion: osVersion,
                vendorId: vendorId,
                isDebugging: isDebugging,
                systemBootTimestamp: sysctl.systemBootTimestamp,
                runId: runId
            )
            appState.isActive = isActive
            appState.wasTerminated = wasTerminated
            appState.isSDKRunning = isSDKRunning
            return appState
        }
        
        func storePreviousAppState(_ appState: SentryAppState) {
            fileManager.store(appState)
            fileManager.moveAppStateToPreviousAppState()
        }
    }
    
    private var fixture: Fixture!
    
    override func setUpWithError() throws {
        try super.setUpWithError()
        fixture = try Fixture()
        SentrySDKInternal.startInvocations = 1
    }
    
    override func tearDown() {
        super.tearDown()
        fixture.fileManager.deleteAllFolders()
        // swiftlint:disable:next avoid_clear_test_state - just disabled to allow adding the SwiftLint rule. Please double check if you can remove this when touching this.
        clearTestState()
    }
    
    func testIsWatchdogTermination_whenHangEvidenceIsNotClassified_shouldNotConsumeIt() throws {
        // -- Arrange --
        let oldRun = SentryCurrentRun()
        let newRun = SentryCurrentRun()
        let previous = fixture.createAppState(runId: oldRun.id)
        let current = fixture.createAppState(runId: newRun.id)
        fixture.options.experimental.hangs.enableV3 = true
        fixture.storePreviousAppState(previous)
        try recordHang(.ongoing, runId: oldRun.id, appState: previous)
        let receiving = makeHangStore(runId: newRun.id)
        let sut = fixture.getSut(customCurrentAppState: current, appHangStore: receiving)

        // -- Act and assert --
        XCTAssertTrue(sut.isWatchdogTermination())
        XCTAssertNotNil(receiving.classifyPreviousRun(currentAppState: current, crashedLastLaunch: false))
        XCTAssertFalse(sut.isWatchdogTermination())
    }

    func testIsWatchdogTermination_whenV3EvidenceExists_shouldOnlySuppressTheSameFatalHang() throws {
        let oldRun = SentryCurrentRun()
        let newRun = SentryCurrentRun()
        let previous = fixture.createAppState(runId: oldRun.id)
        let current = fixture.createAppState(runId: newRun.id)
        fixture.options.experimental.hangs.enableV3 = true
        previous.isANROngoing = true
        fixture.storePreviousAppState(previous)

        for (outcome, matchingRun, crashed, expected) in [(SentryAppHangEpisode.Outcome.ongoing, true, false, false),
                                                          (.ongoing, false, false, true), (.recovered, true, false, true),
                                                          (.interrupted, true, false, true), (.ongoing, true, true, false)] {
            // -- Arrange --
            try recordHang(outcome, runId: matchingRun ? oldRun.id : SentryCurrentRun().id, appState: previous)
            fixture.crashReporterState.internalCrashedLastLaunch = crashed
            let receiving = makeHangStore(runId: newRun.id)
            receiving.classifyPreviousRun(currentAppState: current, crashedLastLaunch: crashed)
            receiving.restoreReports(now: current.systemBootTimestamp.addingTimeInterval(10))
            let sut = fixture.getSut(customCurrentAppState: current, appHangStore: receiving)

            // -- Act and assert --
            XCTAssertEqual(sut.isWatchdogTermination(), expected, "\(outcome), matching run: \(matchingRun), crashed: \(crashed)")
        }
    }

    private func makeHangStore(runId: SentryCurrentRun.ID) -> SentryAppHangStore {
        SentryAppHangStore(
            fileManager: fixture.fileManager, runId: runId, crashReporterState: fixture.crashReporterState, reportQueue: fixture.dispatchQueue,
            persistence: SentryDefaultAppHangEpisodePersistence(collections: SentryDefaultHangCollectionStore(fileManager: fixture.fileManager))
        )
    }

    private func recordHang(_ outcome: SentryAppHangEpisode.Outcome, runId: SentryCurrentRun.ID, appState: SentryAppState) throws {
        let observedAt = appState.systemBootTimestamp.addingTimeInterval(10)
        let episode = SentryAppHangEpisode(
            id: UUID(), startedAt: observedAt.addingTimeInterval(-1), observedAt: observedAt,
            foregroundObservationEndedAt: outcome == .ongoing ? nil : observedAt, backgroundedAt: nil,
            duration: .seconds(1), outcome: outcome
        )
        let backend = try SentryMmapHangPersistence(
            id: .init(rawValue: episode.id), createdAt: episode.observedAt, sdkVersion: "1.2.3",
            capacities: .init(images: 1, frames: 1, nodes: 1, stringBytes: 32),
            store: SentryDefaultHangCollectionStore(fileManager: fixture.fileManager)
        )
        try backend.publishEpisode(
            .init(episode: episode, runId: runId, crashHandlerEnabled: true, profilingStartedAt: nil, profilingEndedAt: nil)
        )
    }

    // MARK: - Watchdog Termination Tracking Disabled
    
    func testIsWatchdogTermination_whenTrackingDisabled_shouldReturnFalse() {
        // -- Arrange --
        fixture.options.enableWatchdogTerminationTracking = false
        let sut = fixture.getSut()
        
        // -- Act --
        let result = sut.isWatchdogTermination()
        
        // -- Assert --
        XCTAssertFalse(result)
    }
    
    // MARK: - No Previous App State
    
    func testIsWatchdogTermination_whenNoPreviousAppState_shouldReturnFalse() {
        // -- Arrange --
        let sut = fixture.getSut()
        // No previous app state stored
        
        // -- Act --
        let result = sut.isWatchdogTermination()
        
        // -- Assert --
        XCTAssertFalse(result)
    }
    
    // MARK: - Simulator Build
    
    func testIsWatchdogTermination_whenSimulatorBuild_shouldReturnFalse() {
        // -- Arrange --
        fixture.storePreviousAppState(fixture.createAppState())
        let sut = fixture.getSut(isSimulatorBuild: true)
        
        // -- Act --
        let result = sut.isWatchdogTermination()
        
        // -- Assert --
        XCTAssertFalse(result)
    }
    
    // MARK: - Release Name Changes
    
    func testIsWatchdogTermination_whenDifferentReleaseName_shouldReturnFalse() {
        // -- Arrange --
        fixture.storePreviousAppState(fixture.createAppState(releaseName: "0.9.0"))
        let currentAppState = fixture.createAppState(releaseName: "1.0.0")
        let sut = fixture.getSut(customCurrentAppState: currentAppState)
        
        // -- Act --
        let result = sut.isWatchdogTermination()
        
        // -- Assert --
        XCTAssertFalse(result)
    }
    
    // MARK: - OS VersVersion Changes
    
    func testIsWatchdogTermination_whenDifferentOSVersion_shouldReturnFalse() {
        // -- Arrange --
        fixture.storePreviousAppState(fixture.createAppState(osVersion: "16.0"))
        let currentAppState = fixture.createAppState(osVersion: "17.0")
        let sut = fixture.getSut(customCurrentAppState: currentAppState)
        
        // -- Act --
        let result = sut.isWatchdogTermination()
        
        // -- Assert --
        XCTAssertFalse(result)
    }
    
    // MARK: - System Boot Timestamp Changes
    
    func testIsWatchdogTermination_whenDifferentBootTimestamp_shouldReturnFalse() {
        // -- Arrange --
        let previousAppState = SentryAppState(
            releaseName: "1.0.0",
            osVersion: "17.0",
            vendorId: TestData.someUUID,
            isDebugging: false,
            systemBootTimestamp: fixture.sysctl.systemBootTimestamp.addingTimeInterval(-3_600)
        )
        previousAppState.isActive = true
        fixture.storePreviousAppState(previousAppState)
        let sut = fixture.getSut()
        
        // -- Act --
        let result = sut.isWatchdogTermination()
        
        // -- Assert --
        XCTAssertFalse(result)
    }
    
    // MARK: - Vendor ID Changes
    
    func testIsWatchdogTermination_whenDifferentVendorId_shouldReturnFalse() {
        // -- Arrange --
        fixture.storePreviousAppState(fixture.createAppState(vendorId: "different-vendor-id"))
        let currentAppState = fixture.createAppState(vendorId: TestData.someUUID)
        let sut = fixture.getSut(customCurrentAppState: currentAppState)
        
        // -- Act --
        let result = sut.isWatchdogTermination()
        
        // -- Assert --
        XCTAssertFalse(result)
    }
    
    func testIsWatchdogTermination_whenPreviousVendorIdNil_shouldReturnFalse() {
        // -- Arrange --
        fixture.storePreviousAppState(fixture.createAppState(vendorId: nil))
        let currentAppState = fixture.createAppState(vendorId: TestData.someUUID)
        let sut = fixture.getSut(customCurrentAppState: currentAppState)
        
        // -- Act --
        let result = sut.isWatchdogTermination()
        
        // -- Assert --
        XCTAssertFalse(result)
    }
    
    func testIsWatchdogTermination_whenCurrentVendorIdNil_shouldReturnFalse() {
        // -- Arrange --
        fixture.storePreviousAppState(fixture.createAppState(vendorId: TestData.someUUID))
        let currentAppState = fixture.createAppState(vendorId: nil)
        let sut = fixture.getSut(customCurrentAppState: currentAppState)
        
        // -- Act --
        let result = sut.isWatchdogTermination()
        
        // -- Assert --
        XCTAssertFalse(result)
    }
    
    func testIsWatchdogTermination_whenBothVendorIdsNil_shouldReturnFalse() {
        // -- Arrange --
        fixture.storePreviousAppState(fixture.createAppState(vendorId: nil))
        let currentAppState = fixture.createAppState(vendorId: nil)
        let sut = fixture.getSut(customCurrentAppState: currentAppState)
        
        // -- Act --
        let result = sut.isWatchdogTermination()
        
        // -- Assert --
        XCTAssertFalse(result)
    }
    
    // MARK: - Debugging
    
    func testIsWatchdogTermination_whenWasDebugging_shouldReturnFalse() {
        // -- Arrange --
        fixture.storePreviousAppState(fixture.createAppState(isDebugging: true))
        let currentAppState = fixture.createAppState()
        let sut = fixture.getSut(customCurrentAppState: currentAppState)
        
        // -- Act --
        let result = sut.isWatchdogTermination()
        
        // -- Assert --
        XCTAssertFalse(result)
    }
    
    // MARK: - Normal Termination
    
    func testIsWatchdogTermination_whenWasTerminated_shouldReturnFalse() {
        // -- Arrange --
        fixture.storePreviousAppState(fixture.createAppState(wasTerminated: true))
        let currentAppState = fixture.createAppState()
        let sut = fixture.getSut(customCurrentAppState: currentAppState)
        
        // -- Act --
        let result = sut.isWatchdogTermination()
        
        // -- Assert --
        XCTAssertFalse(result)
    }
    
    // MARK: - Crash Last Launch
    
    func testIsWatchdogTermination_whenActiveCrashReporterCrashedLastLaunch_shouldReturnFalse() {
        // -- Arrange --
        let activeCrashReporterState = TestSentryCrashReporterState()
        activeCrashReporterState.internalCrashedLastLaunch = true
        fixture.storePreviousAppState(fixture.createAppState())
        let currentAppState = fixture.createAppState()
        let sut = fixture.getSut(
            customCurrentAppState: currentAppState,
            activeCrashReporterState: activeCrashReporterState
        )
        
        // -- Act --
        let result = sut.isWatchdogTermination()
        
        // -- Assert --
        XCTAssertFalse(fixture.crashReporterState.crashedLastLaunch)
        XCTAssertFalse(result)
    }
    
    // MARK: - SDK Not Running
    
    func testIsWatchdogTermination_whenSDKNotRunning_shouldReturnFalse() {
        // -- Arrange --
        fixture.storePreviousAppState(fixture.createAppState(isSDKRunning: false))
        let currentAppState = fixture.createAppState()
        let sut = fixture.getSut(customCurrentAppState: currentAppState)
        
        // -- Act --
        let result = sut.isWatchdogTermination()
        
        // -- Assert --
        XCTAssertFalse(result)
    }
    
    // MARK: - App Not Active
    
    func testIsWatchdogTermination_whenAppNotActive_shouldReturnFalse() {
        // -- Arrange --
        fixture.storePreviousAppState(fixture.createAppState(isActive: false))
        let currentAppState = fixture.createAppState()
        let sut = fixture.getSut(customCurrentAppState: currentAppState)
        
        // -- Act --
        let result = sut.isWatchdogTermination()
        
        // -- Assert --
        XCTAssertFalse(result)
    }
    
    // MARK: - ANR Ongoing
    
    func testIsWatchdogTermination_whenANROngoing_shouldReturnFalse() {
        // -- Arrange --
        let previousAppState = fixture.createAppState()
        previousAppState.isANROngoing = true
        fixture.storePreviousAppState(previousAppState)
        let currentAppState = fixture.createAppState()
        let sut = fixture.getSut(customCurrentAppState: currentAppState)
        
        // -- Act --
        let result = sut.isWatchdogTermination()
        
        // -- Assert --
        XCTAssertFalse(result)
    }

    func testIsWatchdogTermination_whenV3SelectedAndLegacyANROngoing_shouldReturnTrue() {
        // -- Arrange --
        fixture.options.experimental.hangs.enableV3 = true
        let previousAppState = fixture.createAppState()
        previousAppState.isANROngoing = true
        fixture.storePreviousAppState(previousAppState)
        let sut = fixture.getSut(customCurrentAppState: fixture.createAppState())

        // -- Act --
        let result = sut.isWatchdogTermination()

        // -- Assert --
        XCTAssertTrue(result)
    }
    
    // MARK: - SDK Started Multiple Times
    
    func testIsWatchdogTermination_whenSDKStartedMultipleTimes_shouldReturnFalse() {
        // -- Arrange --
        SentrySDKInternal.startInvocations = 2
        fixture.storePreviousAppState(fixture.createAppState())
        let currentAppState = fixture.createAppState()
        let sut = fixture.getSut(customCurrentAppState: currentAppState)
        
        // -- Act --
        let result = sut.isWatchdogTermination()
        
        // -- Assert --
        XCTAssertFalse(result)
    }
    
    // MARK: - Valid Watchdog Termination
    
    func testIsWatchdogTermination_whenAllConditionsMet_shouldReturnTrue() {
        // -- Arrange --
        fixture.storePreviousAppState(fixture.createAppState())
        let currentAppState = fixture.createAppState()
        let sut = fixture.getSut(customCurrentAppState: currentAppState)
        
        // -- Act --
        let result = sut.isWatchdogTermination()
        
        // -- Assert --
        XCTAssertTrue(result)
    }

    // MARK: - Terminated Run App State

    func testTerminatedRunAppState_whenAllConditionsMet_shouldReturnPreviousAppState() throws {
        // -- Arrange --
        let previousAppState = fixture.createAppState(runId: SentryCurrentRun.ID(rawValue: "terminated-run-id"))
        fixture.storePreviousAppState(previousAppState)
        let sut = fixture.getSut(customCurrentAppState: fixture.createAppState(runId: SentryCurrentRun.ID(rawValue: "current-run-id")))

        // -- Act --
        let result = sut.terminatedRunAppState()

        // -- Assert --
        let terminatedRunAppState = try XCTUnwrap(result)
        XCTAssertEqual(terminatedRunAppState.runId, SentryCurrentRun.ID(rawValue: "terminated-run-id"))
        XCTAssertEqual(terminatedRunAppState, previousAppState)
    }

    func testTerminatedRunAppState_whenPreviousAppStateHasNoRunId_shouldStillReturnIt() throws {
        // -- Arrange --
        fixture.storePreviousAppState(fixture.createAppState())
        let sut = fixture.getSut(customCurrentAppState: fixture.createAppState())

        // -- Act --
        let result = sut.terminatedRunAppState()

        // -- Assert --
        let terminatedRunAppState = try XCTUnwrap(result)
        XCTAssertNil(terminatedRunAppState.runId)
    }

    func testTerminatedRunAppState_whenNotAWatchdogTermination_shouldReturnNil() {
        // -- Arrange --
        let previousAppState = fixture.createAppState(runId: SentryCurrentRun.ID(rawValue: "terminated-run-id"))
        previousAppState.wasTerminated = true
        fixture.storePreviousAppState(previousAppState)
        let sut = fixture.getSut(customCurrentAppState: fixture.createAppState())

        // -- Act --
        let result = sut.terminatedRunAppState()

        // -- Assert --
        XCTAssertNil(result)
    }
}

#endif
