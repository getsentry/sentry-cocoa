internal import _SentryPrivate
internal import KSCrashRecording
internal import KSCrashRecordingCore
import Foundation

extension SentryKSCrash {
    protocol Installing {
        /// Install the crash handler with the configuration supplied at initialization.
        /// - Throws: Any error from `KSCrash.installWithConfiguration(_:error:)`.
        func install() throws

        /// Uninstall the crash handler for the current SDK lifecycle.
        func uninstall()

        /// Processes all reports recorded during previous runs.
        func sendAllReports(
            reportProcessor: SentryStoredCrashReportProcessor,
            dispatchQueue: SentryDispatchQueueWrapper,
            processingSession: ReportProcessingSession
        )

        /// Whether the previous run crashed.
        var crashedLastLaunch: Bool { get }

        /// Whether this installer has successfully installed for the current SDK lifecycle.
        ///
        /// Tracked separately from KSCrash's process-lifetime `reportStore`, which stays
        /// non-nil after `SentrySDK.close()`.
        var installed: Bool { get }

        /// Total active time elapsed since the previous crash.
        var activeDurationSinceLastCrash: TimeInterval { get }

        /// Adds additional user information to the crash handler
        func setUserInfo(_ userInfo: [String: Any])

        #if os(macOS) && !SENTRY_NO_UI_FRAMEWORK
        /// The fatal NSException handler installed by the active crash backend.
        var uncaughtExceptionHandler: (@convention(c) (NSException) -> Void)? { get }
        #endif
    }

    /// Configures and installs a crash handler.
    final class Installer: SentryKSCrash.Installing {
        struct Configuration {
            let installPath: URL
            let appName: String
            let monitors: MonitorType
            let enableMemoryIntrospection: Bool
            let enableSwapCxaThrow: Bool
            let enableSwiftAsyncStackTraces: Bool
            let managedRuntimeBuild: Bool
            var enableCPPExceptionMonitor = true

            // Match KSCrash's default layout so the metadata reader can prioritize reports
            // without decoding the full JSON. KSCrash 3.x embeds timestamps in filenames.
            var reportsPath: URL {
                installPath.appendingPathComponent(CrashReportStore.defaultInstallSubfolder, isDirectory: true)
            }

            var runSidecarsPath: URL {
                installPath.appendingPathComponent("RunSidecars", isDirectory: true)
            }
        }

        private enum ReportDeliveryError: LocalizedError {
            case reportNotFound
            case reportFromCurrentRun

            var errorDescription: String? {
                switch self {
                case .reportNotFound:
                    return "Report not found."
                case .reportFromCurrentRun:
                    return "Report belongs to the current run and may still be updated."
                }
            }
        }

        private struct State {
            var installed = false
            var usesConfiguredReportStore = false
        }

        private let state = SentryMutex(State())
        private let configuration: Configuration
        private let startupCrashFlush: SentryStartupCrashFlush
        private let getReportStore: () -> CrashReportStore?

        var installed: Bool { state.withLock { $0.installed } }

        init(
            configuration: Configuration,
            startupCrashFlush: SentryStartupCrashFlush,
            getReportStore: @escaping () -> CrashReportStore? = { KSCrash.shared.reportStore }
        ) {
            self.configuration = configuration
            self.startupCrashFlush = startupCrashFlush
            self.getReportStore = getReportStore
        }

        /// KSCrash copies plugins only on the first process-lifetime install, so this monitor
        /// must outlive any single SDK lifecycle.
        private static let attachmentsMonitor = SentryKSCrash.AttachmentsMonitor()

        /// Replaces KSCrash's built-in Signal monitor so the constructor-installed handler stays
        /// below Mono/.NET for the entire process lifetime.
        private final class ManagedSignalMonitor: NSObject, MonitorPlugin, @unchecked Sendable {
            let api = sentrykscrash_managedSignal_getAPI()
        }
        private static let managedSignalMonitor = ManagedSignalMonitor()

        static func configuredMonitors(
            _ monitors: MonitorType,
            managedRuntimeBuild: Bool
        ) -> MonitorType {
            guard managedRuntimeBuild else { return monitors }
            // The plugin replaces Signal, while Mach must be disabled so the managed runtime
            // receives faults before native crash capture.
            return monitors.subtracting([.machException, .signal])
        }

        /// KSCrash reads its monitor set only on the first process-lifetime install. Toggling a
        /// registered monitor lets every SDK start apply the current setting.
        static func setMonitor(_ monitor: UnsafePointer<KSCrashMonitorAPI>?, enabled: Bool) {
            guard let api = monitor?.pointee, let setEnabled = api.setEnabled else {
                SentrySDKLog.warning("KSCrash monitor is not registered; can't change whether it's enabled.")
                return
            }
            setEnabled(enabled, api.context)
        }

        static func installCrashHandler(_ operation: () throws -> Void) throws {
            // KSCrash activates monitors before install returns. Enable persistence first so a
            // crash _during_ installation is not suppressed by the SDK lifecycle callback.
            sentrykscrash_setReportPersistenceEnabled(true)
            do {
                try operation()
            } catch let error as NSError
                        where error.domain == "KSCrashErrorDomain" && error.code == 1 /* KSCrashInstallErrorAlreadyInstalled */ {
                // KSCrash holds a process-lifetime C flag, so install() fails on every
                // subsequent call within the same process (usually tests and SDK re-init).
                // The crash handler is already running, so we treat this as success.
                SentrySDKLog.debug("KSCrash already installed; continuing.")
            } catch {
                sentrykscrash_setReportPersistenceEnabled(false)
                throw error
            }
        }

        static func buildKSCrashConfiguration(from configuration: Configuration) -> KSCrashConfiguration {
            let config = KSCrashConfiguration()

            config.installPath = configuration.installPath.path
            config.reportStoreConfiguration.appName = configuration.appName
            config.reportStoreConfiguration.reportsPath = configuration.reportsPath.path
            config.monitors = Self.configuredMonitors(
                configuration.monitors,
                managedRuntimeBuild: configuration.managedRuntimeBuild
            )
            config.enableMemoryIntrospection = configuration.enableMemoryIntrospection
            config.enableSwapCxaThrow = configuration.enableSwapCxaThrow
            config.enableSwiftAsyncStackTraces = configuration.enableSwiftAsyncStackTraces
            config.reportStoreConfiguration.reportCleanupPolicy = .onSuccess
            config.plugins = configuration.managedRuntimeBuild
                ? [Self.attachmentsMonitor, Self.managedSignalMonitor]
                : [Self.attachmentsMonitor]

            config.willWriteReportCallback = sentrykscrash_willWriteReport
            config.isWritingReportCallback = sentrykscrash_isWritingReport
            config.didWriteReportCallback = sentrykscrash_didWriteReport

            return config
        }

        func install() throws {
            let config = Self.buildKSCrashConfiguration(from: configuration)

            sentryThreadInspectionWillInstallCrashHandler()
            var inspectionInstallationSucceeded = false
            defer { sentryThreadInspectionDidInstallCrashHandler(inspectionInstallationSucceeded) }
            try installCrashHandler(using: {
                try KSCrash.shared.install(with: config)
            }, onInstalled: {
                // Distinguish reports written with lifetime-aware C++ V2 capture from older reports.
                KSCrash.shared.setUserInfo(configuration.enableSwapCxaThrow, forKey: "sentry_cpp_throw_stack")
                Self.setMonitor(kscm_getMonitor("CPPException"), enabled: configuration.enableCPPExceptionMonitor)
                inspectionInstallationSucceeded = true
            })
            #if SENTRY_CRASH_E2E
            SentryKSCrash.CrashE2ETestHook.installSyntheticAttachmentProviders()
            SentryKSCrash.CrashE2ETestHook.installReplayCheckpointIfNeeded()
            SentryKSCrash.CrashE2ETestHook.installFailingAttachmentProviderIfNeeded()
            #endif
        }

        func installCrashHandler(using operation: () throws -> Void, onInstalled: () -> Void = {}) throws {
            var acceptedConfiguration = false
            try Self.installCrashHandler {
                try operation()
                acceptedConfiguration = true
            }
            onInstalled()
            state.withLock {
                // An already-installed KSCrash keeps its original store, which may have other paths.
                $0.usesConfiguredReportStore = $0.usesConfiguredReportStore || acceptedConfiguration
                $0.installed = true
            }
        }

        func uninstall() {
            state.withLock { state in
                guard state.installed else { return }
                sentrykscrash_setReportPersistenceEnabled(false)
                state.installed = false
            }
        }

        func sendAllReports(
            reportProcessor: SentryStoredCrashReportProcessor,
            dispatchQueue: SentryDispatchQueueWrapper,
            processingSession: ReportProcessingSession
        ) {
            guard let reportStore = getReportStore() else {
                SentrySDKLog.error("KSCrash report store is unavailable; retaining crash reports.")
                return
            }

            // KSCrash's sendReport reads from its shared sink after decoding. Keep this
            // filter local so a deferred send can't move to a new SDK lifecycle on restart.
            let reportFilter = SentryKSCrash.ReportFilter(
                reportProcessor: reportProcessor,
                dispatchQueue: dispatchQueue,
                processingSession: processingSession
            )
            let currentRunID = String(cString: kscrash_getRunID())
            // If KSCrash was already installed, its report IDs may belong to another directory.
            // Leave this directory for a fresh process that installs KSCrash here and reaches cleanup.
            let attachmentCleanupPath = state.withLock { $0.usesConfiguredReportStore ? configuration.installPath : nil }
            let startupCrashFlush = self.startupCrashFlush
            let reportStoreSender = SentryKSCrash.ReportStoreSender(
                sendReport: { reportID, onCompletion in
                    guard let report = reportStore.report(for: reportID) else {
                        onCompletion(0, ReportDeliveryError.reportNotFound)
                        return
                    }
                    let reportHeader = report.value["report"] as? [AnyHashable: Any]
                    guard reportHeader?["run_id"] as? String != currentRunID else {
                        onCompletion(0, ReportDeliveryError.reportFromCurrentRun)
                        return
                    }
                    reportFilter.filterReports([report]) { filteredReports, error in
                        // A nil error consumes captured and permanently invalid reports alike.
                        if error == nil {
                            reportStore.deleteReport(with: reportID)
                        }
                        onCompletion(filteredReports?.count ?? 0, error)
                    }
                },
                cleanupOrphanedSidecars: {
                    reportStore.cleanupOrphanedRunSidecars()
                    if let attachmentCleanupPath {
                        // Keep attachments for reports still on disk, including those awaiting retry.
                        let reportIDs = Set(reportStore.reportIDs.map(\.int64Value))
                        SentryKSCrash.AttachmentsMonitor.Layout.removeOrphanedPayloadDirectories(at: attachmentCleanupPath, keeping: reportIDs)
                    }
                    #if SENTRY_CRASH_E2E
                    SentryKSCrash.CrashE2ETestHook.markReportProcessingComplete()
                    #endif
                },
                processingSession: processingSession,
                dispatchQueue: dispatchQueue
            )
            reportStoreSender.sendAllReports(
                reportStore.reportIDs.map { $0.int64Value },
                // Process startup crashes before regular reports can move delivery off-thread.
                prioritizing: startupCrashClassifier(readFullReport: { reportStore.report(for: $0)?.value }),
                // Flush the completed startup phase once before regular delivery begins.
                onPrioritizedReportsCompleted: {
                    startupCrashFlush.flushAfterReplayRecoveryIdle()
                }
            )
        }

        func startupCrashClassifier(
            readFullReport: @escaping (Int64) -> [AnyHashable: Any]?,
            readSystemContext: @escaping (String) -> [AnyHashable: Any]? = ReportMetadataReader.stitchSystemSidecar
        ) -> (Int64) -> Bool {
            let usesConfiguredReportStore = state.withLock { $0.usesConfiguredReportStore }
            var reportMetadataReader = ReportMetadataReader(
                reportsPath: configuration.reportsPath,
                appName: configuration.appName,
                runSidecarsPath: configuration.runSidecarsPath,
                readSystemContext: readSystemContext
            )
            return { reportID in
                if usesConfiguredReportStore, let isStartupCrash = reportMetadataReader.isStartupCrash(reportID: reportID) {
                    return isStartupCrash
                }

                // Recrash reports can have a nested report before the outer header, and
                // a retained store may use different paths. Classify them before the startup flush.
                return readFullReport(reportID).map(ReportFilterCore.isStartupCrash) ?? false
            }
        }

        var crashedLastLaunch: Bool { KSCrash.shared.crashedLastLaunch }
        var activeDurationSinceLastCrash: TimeInterval { KSCrash.shared.activeDurationSinceLastCrash }

        #if os(macOS) && !SENTRY_NO_UI_FRAMEWORK
        var uncaughtExceptionHandler: (@convention(c) (NSException) -> Void)? {
            KSCrash.shared.uncaughtExceptionHandler
        }
        #endif

        func setUserInfo(_ userInfo: [String: Any]) {
            guard installed else {
                SentrySDKLog.debug("KSCrash must be installed before calling setUserInfo(_:)")
                return
            }

            for (key, value) in userInfo {
                switch value {
                case let value as String:
                    KSCrash.shared.setUserInfo(value, forKey: key)
                case let value as Int:
                    KSCrash.shared.setUserInfo(value, forKey: key)
                case let value as UInt:
                    KSCrash.shared.setUserInfo(value, forKey: key)
                case let value as Double:
                    KSCrash.shared.setUserInfo(value, forKey: key)
                case let value as Bool:
                    KSCrash.shared.setUserInfo(value, forKey: key)
                case let value as Date:
                    KSCrash.shared.setUserInfo(value, forKey: key)
                default:
                    SentrySDKLog.debug("Dropping '\(key): \(value) as it's not a supported type")
                }
            }
        }

        /// Registers the crash-time screenshot writer. Pass `nil` to disable capture.
        static func setScreenshotProvider(_ provider: SentryKSCrashAttachmentsScreenshotWriter?) {
            Self.attachmentsMonitor.setScreenshotWriter(provider)
        }

        /// Registers the crash-time view-hierarchy writer. Pass `nil` to disable capture.
        static func setViewHierarchyProvider(_ provider: SentryKSCrashAttachmentsViewHierarchyWriter?) {
            Self.attachmentsMonitor.setViewHierarchyWriter(provider)
        }
    }
}
