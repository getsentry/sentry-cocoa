@_spi(Private) import SentryTestUtils
@_spi(Private) @testable import Sentry
import _SentryPrivate

final class MockKSCrashDependencies: SentryKSCrash.DependencyProvider {
    typealias Installing = MockKSCrashInstaller

    let kscrashInstaller: MockKSCrashInstaller
    private(set) var installerConfigurations: [SentryKSCrash.Installer.Configuration] = []
    let testDispatchQueueWrapper: TestSentryDispatchQueueWrapper
    let fileManager: SentryFileManager?
    let dateProvider: SentryCurrentDateProvider
    let currentRun: SentryCurrentRun
    var dispatchQueueWrapper: SentryDispatchQueueWrapper { testDispatchQueueWrapper }
    let crashHandlerEventSource = TestEventSources.crashHandlerEventSource()

    init(
        installer: MockKSCrashInstaller = .init(),
        dispatchQueueWrapper: TestSentryDispatchQueueWrapper = .init(),
        fileManager: SentryFileManager? = nil,
        dateProvider: SentryCurrentDateProvider = TestCurrentDateProvider(),
        currentRun: SentryCurrentRun = SentryCurrentRun(id: SentryCurrentRun.ID(rawValue: "run-id"))
    ) {
        self.kscrashInstaller = installer
        self.testDispatchQueueWrapper = dispatchQueueWrapper
        self.fileManager = fileManager
        self.dateProvider = dateProvider
        self.currentRun = currentRun
    }

    func makeKSCrashInstaller(configuration: SentryKSCrash.Installer.Configuration) -> MockKSCrashInstaller {
        installerConfigurations.append(configuration)
        return kscrashInstaller
    }

    func getPreviousRunSessionFinalizer(
        options: Options,
        crashedLastLaunch: Bool,
        activeDurationSinceLastCrash: TimeInterval
    ) -> PreviousRunSessionFinalizer? {
        guard let fileManager else { return nil }
        let container = SentryDependencyContainer.sharedInstance()
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        let watchdogLogic = SentryWatchdogTerminationLogic(
            options: options,
            activeCrashReporterState: container.activeCrashReporterState,
            isSimulatorBuild: {
#if targetEnvironment(simulator)
                true
#else
                false
#endif
            }(),
            appStateManager: container.appStateManager
        )
        return PreviousRunSessionFinalizer(
            crashedLastLaunch: crashedLastLaunch,
            activeDurationSinceLastCrash: activeDurationSinceLastCrash,
            watchdogTerminationLogic: watchdogLogic,
            fileManager: fileManager,
            dateProvider: dateProvider
        )
#else
        return PreviousRunSessionFinalizer(
            crashedLastLaunch: crashedLastLaunch,
            activeDurationSinceLastCrash: activeDurationSinceLastCrash,
            fileManager: fileManager,
            dateProvider: dateProvider
        )
#endif
    }
}

final class MockKSCrashInstaller: SentryKSCrash.Installing {
    let installInvocations = Invocations<Void>()
    let uninstallInvocations = Invocations<Void>()
    public var shouldThrow: Error?
    public var crashedLastLaunch: Bool = false
    public var installed: Bool = false
    public var activeDurationSinceLastCrash: TimeInterval = 0
    public var sendAllReportsInvocations: [SentryStoredCrashReportProcessor] = []
    public var sendAllReportsDispatchQueues: [SentryDispatchQueueWrapper] = []
    public var sendAllReportsProcessingSessions: [SentryKSCrash.ReportProcessingSession] = []
    public var onSendAllReports: (() -> Void)?
    public var setUserInfoInvocations: [[String: Any]] = []
    #if os(macOS) && !SENTRY_NO_UI_FRAMEWORK
    public var uncaughtExceptionHandler: (@convention(c) (NSException) -> Void)?
    #endif

    public init() {}

    public func install() throws {
        installInvocations.record(())
        if let error = shouldThrow { throw error }
        installed = true
    }

    public func uninstall() {
        uninstallInvocations.record(())
        installed = false
    }

    public func setUserInfo(_ userInfo: [String: Any]) {
        setUserInfoInvocations.append(userInfo)
    }

    public func sendAllReports(
        reportProcessor: SentryStoredCrashReportProcessor,
        dispatchQueue: SentryDispatchQueueWrapper,
        processingSession: SentryKSCrash.ReportProcessingSession
    ) {
        sendAllReportsInvocations.append(reportProcessor)
        sendAllReportsDispatchQueues.append(dispatchQueue)
        sendAllReportsProcessingSessions.append(processingSession)
        onSendAllReports?()
    }
}
