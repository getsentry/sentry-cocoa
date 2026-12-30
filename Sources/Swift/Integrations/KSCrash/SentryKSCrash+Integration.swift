internal import _SentryPrivate
internal import KSCrashRecording
import Foundation

/// Best-effort crash-time persistence of the span bound to the current scope.
private let persistTraceWhenCrashing: @convention(c) () -> Void = {
    let scope = SentrySDKInternal.currentHub().scope
    guard let span = scope.span as? SentrySpanInternal else {
        SentrySDKLog.debug("No span found in current scope, skipping transaction finish and save")
        return
    }
    span.tracer?.finishForCrash()
}

// MARK: - Integration
extension SentryKSCrash {
    typealias DependencyProvider = SentryKSCrash.InstallerProvider & DateProviderProvider & DispatchQueueWrapperProvider & FileManagerProvider & PreviousRunSessionFinalizerBuilder & CurrentRunProvider & CrashHandlerEventSourceProvider

    /// Crash detectors matching SentryCrash's production monitor set:
    /// Mach exceptions, signals, C++ exceptions, and NSExceptions.
    /// KSCrash unconditionally adds its required infrastructure monitors on top of
    /// the crash detectors passed here.
    static let productionSafeMonitors: MonitorType = [
        .machException,
        .signal,
        .cppException,
        .nsException
    ]

    final class Integration<Dependencies: DependencyProvider>: NSObject, SwiftIntegration {
        private weak var options: Options?
        private let installer: Dependencies.Installing
        private var scopeConfiguration: SentryKSCrash.Scope.Configuration?
        private let reportProcessingSession = ReportProcessingSession()
        #if os(macOS) && !SENTRY_NO_UI_FRAMEWORK
        private let nsExceptionHandlerOwner = NSObject()
        #endif

        // MARK: - Initialization

        init?(with options: Options, dependencies: Dependencies) {
            guard options.enableCrashHandler else {
                SentrySDKLog.debug("Not going to enable \(Self.name) because enableCrashHandler is disabled.")
                return nil
            }

            let installer = dependencies.makeKSCrashInstaller(configuration: Self.installerConfiguration(for: options))
            self.options = options
            self.installer = installer
            super.init()

            // SIGTERM is deliberately not configurable here. KSCrash catches and re-raises it as a
            // clean exit without writing a report.
            do {
                try installer.install()
            } catch {
                SentrySDKLog.error("KSCrash install failed: \(error)")
                return nil
            }

            self.scopeConfiguration = SentryKSCrash.Scope.Configuration(
                installer: installer,
                options: options,
                currentRun: dependencies.currentRun
            )

            #if os(macOS) && !SENTRY_NO_UI_FRAMEWORK
            SentryNSExceptionCaptureHelper.setUncaughtExceptionHandler(
                installer.uncaughtExceptionHandler,
                owner: nsExceptionHandlerOwner
            )
            if options.enableSwizzling && options.enableUncaughtNSExceptionReporting {
                SentryUncaughtNSExceptions.configureCrashOnExceptions()
                SentryUncaughtNSExceptions.swizzleNSApplicationReportException()
                SentryUncaughtNSExceptions.swizzleNSApplicationCrashOnException()
            }
            #endif

            configureTracingWhenCrashing(options)

            if installer.crashedLastLaunch {
                SentrySDKInternal.fatalDetected = true
            }

            let finalizer = dependencies.getPreviousRunSessionFinalizer(
                options: options,
                crashedLastLaunch: installer.crashedLastLaunch,
                activeDurationSinceLastCrash: installer.activeDurationSinceLastCrash
            )
            finalizer?.finalizeIfNeeded()

            processStoredReports(options: options, dependencies: dependencies)
        }

        private static func installerConfiguration(for options: Options) -> SentryKSCrash.Installer.Configuration {
            // To match KSCrash & SentryCrash, we need to add 'KSCrash/<bundlename>' to the cacheDirectoryPath
            let bundleInfo = Bundle.main.infoDictionary
            let enableCPPExceptionMonitor = SentrySDKInternal.enableUnhandledCPPExceptionReporting
            return .init(
                installPath: installPath(for: options.cacheDirectoryPath, bundleInfo: bundleInfo),
                appName: bundleInfo?["CFBundleName"] as? String ?? "Unknown",
                monitors: productionSafeMonitors,
                enableMemoryIntrospection: options.enableMemoryIntrospection,
                enableSwapCxaThrow: options.enableUnhandledCPPExceptionsV2 && enableCPPExceptionMonitor,
                enableSwiftAsyncStackTraces: options.swiftAsyncStacktraces,
                managedRuntimeBuild: sentrykscrash_isManagedRuntimeBuild(),
                enableCPPExceptionMonitor: enableCPPExceptionMonitor
            )
        }

        private func configureTracingWhenCrashing(_ options: Options) {
            guard options.enablePersistingTracesWhenCrashing else { return }
            sentrykscrash_setSaveTransaction(persistTraceWhenCrashing)
        }

        private func processStoredReports(options: Options, dependencies: Dependencies) {
            let reportProcessor = SentryStoredCrashReportProcessor(
                inAppLogic: SentryInAppLogic(inAppIncludes: options.inAppIncludes),
                crashHandlerEventSource: dependencies.crashHandlerEventSource,
                preserveCrashedSessionOnCaptureFailure: true
            )
            // The installer dispatches regular reports. Keep this call synchronous so
            // startup crashes can be captured and flushed before SDK initialization returns.
            installer.sendAllReports(
                reportProcessor: reportProcessor,
                dispatchQueue: dependencies.dispatchQueueWrapper,
                processingSession: reportProcessingSession
            )
        }

        // MARK: - SwiftIntegration
        static var name: String {
            "SentryCrashIntegration"
        }

        func uninstall() {
            sentrykscrash_setSaveTransaction(nil)
            reportProcessingSession.cancel()
            #if os(macOS) && !SENTRY_NO_UI_FRAMEWORK
            SentryNSExceptionCaptureHelper.clearUncaughtExceptionHandler(forOwner: nsExceptionHandlerOwner)
            #endif
            installer.uninstall()
        }

        // MARK: - Helpers
        /// Get the install path for the crash reporter
        /// This method exists to centralize path building to save rebuilding it manually in tests
        static func installPath(for cacheDirectoryPath: String, bundleInfo: [String: Any]?) -> URL {
            let bundleName = bundleInfo?["CFBundleName"] as? String ?? "Unknown"
            return URL(fileURLWithPath: cacheDirectoryPath, isDirectory: true)
                .appendingPathComponent("KSCrash", isDirectory: true)
                .appendingPathComponent(bundleName.replacingOccurrences(of: "/", with: "-"), isDirectory: true)
                .absoluteURL
        }
    }
}
