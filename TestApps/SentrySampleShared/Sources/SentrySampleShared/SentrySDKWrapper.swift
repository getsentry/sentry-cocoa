// swiftlint:disable file_length function_body_length

import Darwin
import SentrySwift

#if !os(macOS)
import UIKit
#endif // !os(macOS)

public struct SentrySDKWrapper {
    public static let shared = SentrySDKWrapper()
    public static var spanCaptureHandler: ((Span) -> Void)?

    /// The host the sample WebView pages are served under, so they receive the injected trace.
    public static let webViewHost = "webview.sentry-sample.local"

    /// Forwarded to `Options.swizzleClassNameExcludes`. Set before `startSentry()`.
    public static var swizzleClassNameExcludes: Set<String> = []

#if !os(macOS) && !os(tvOS) && !os(watchOS)
    public let feedbackButton = {
        let button = UIButton(type: .custom)
        button.setTitle("BYOB Feedback", for: .normal)
        button.setTitleColor(.blue, for: .normal)
        button.accessibilityIdentifier = "io.sentry.feedback.custom-button"
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }()
#endif // !os(macOS) && !os(tvOS)  && !os(watchOS)

    public func startSentry() {
        if SentrySDK.isEnabled {
            print("SentrySDK already enabled, closing it")
            SentrySDK.close()
        }

        if !SentrySDKOverrides.Special.skipSDKInit.boolValue {
            print("[Sentry] lastRunStatus before start: \(SentrySDK.lastRunStatus)")
            SentrySDK.start(configureOptions: configureSentryOptions(options:))
            print("[Sentry] lastRunStatus after start: \(SentrySDK.lastRunStatus)")
        }

#if os(iOS) || os(tvOS) || os(visionOS)
        if let delay = SentrySDKOverrides.AppStart.extendLaunchDelay.floatValue {
            SentrySDK.extendAppStart()
            let appStartSpan = SentrySDK.getExtendedAppStartSpan()

            let configSpan = appStartSpan?.startChild(operation: "app.init", description: "load configuration")

            DispatchQueue.main.asyncAfter(deadline: .now() + Double(delay) / 2) {
                configSpan?.finish()
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + Double(delay)) {
                appStartSpan?.finish()
            }
        }
#endif // os(iOS) || os(tvOS) || os(visionOS))
    }

    func configureSentryOptions(options: Options) {
        options.dsn = dsn
        if let sampleRate = SentrySDKOverrides.Events.sampleRate.floatValue {
            options.sampleRate = NSNumber(value: sampleRate)
        }
        options.attachAllThreads = SentrySDKOverrides.Events.attachAllThreads.boolValue
        let shouldReportHangEvents = !isBenchmarking && !SentrySDKOverrides.AppHangs.disableTracking.boolValue
        let dropHangEvents = !shouldReportHangEvents || args.contains("--io.sentry.app-hangs.drop-events")
        let terminateBeforeEnqueue = args.contains("--io.sentry.ui-test.hangs.terminate-before-enqueue")
        options.beforeSendWithHint = { event, hint in
            Self.filterEvent(event, hint: hint, dropHangEvents: dropHangEvents, terminateBeforeEnqueue: terminateBeforeEnqueue)
        }
        options.beforeSendSpan = { span in
            guard !SentrySDKOverrides.Spans.rejectAll.boolValue else { return nil }
            SentrySDKWrapper.spanCaptureHandler?(span)
            return span
        }
        options.beforeCaptureScreenshot = { _ in !SentrySDKOverrides.Screenshot.rejectInBeforeCapture.boolValue }
        options.beforeCaptureViewHierarchy = { _ in !SentrySDKOverrides.ViewHierarchy.rejectInBeforeCapture.boolValue }
        options.debug = !SentrySDKOverrides.Special.disableDebugMode.boolValue

#if !os(macOS) && !os(watchOS) && !os(visionOS)
        if #available(iOS 16.0, *), !SentrySDKOverrides.Replay.disable.boolValue {
            options.sessionReplay = SentryReplayOptions(
                sessionSampleRate: SentrySDKOverrides.Replay.sessionSampleRate.floatValue ?? 0,
                onErrorSampleRate: SentrySDKOverrides.Replay.onErrorSampleRate.floatValue ?? 1,
                maskAllText: !SentrySDKOverrides.Replay.disableMaskAllText.boolValue,
                maskAllImages: !SentrySDKOverrides.Replay.disableMaskAllImages.boolValue,
                enableViewRendererV2: !SentrySDKOverrides.Replay.disableViewRendererV2.boolValue,
                // Disable the fast view rendering, because we noticed parts (like the tab bar) are not rendered correctly
                enableFastViewRendering: SentrySDKOverrides.Replay.enableFastViewRendering.boolValue
            )

            // Configure network detail capture for testing
            options.sessionReplay.networkDetailAllowUrls = [
                "httpbin.org"
            ]

            do {
                let sentryDomainRegex = try NSRegularExpression(pattern: ".*\\.sentry\\.io.*", options: [])
                options.sessionReplay.networkDetailDenyUrls = [sentryDomainRegex]
            } catch {
                preconditionFailure("Invalid regex pattern: \(error)")
            }

            options.sessionReplay.networkRequestHeaders = [
                "User-Agent",
                "X-Custom-Header",
                "X-Request-ID"
            ]
            options.sessionReplay.networkResponseHeaders = [
                "Server",
                "Access-Control-Allow-Origin",
                "access-control-allow-credentials"
            ]
            let defaultReplayQuality = options.sessionReplay.quality
            options.sessionReplay.quality = SentryReplayOptions.SentryReplayQuality(rawValue: (SentrySDKOverrides.Replay.quality.stringValue as? NSString)?.integerValue ?? defaultReplayQuality.rawValue) ?? defaultReplayQuality

        }

#endif // !os(macOS) && !os(watchOS) && !os(visionOS)

#if !os(tvOS) && !os(watchOS)
        let enableMetricKit = !SentrySDKOverrides.MetricKit.disable.boolValue
        if enableMetricKit {
            // Unlike enableMetricKit, the report set also captures crash, app launch and memory
            // exception diagnostics.
            options.experimental.metrickit.enabledDiagnosticReports = [.crash, .cpuException, .diskWriteException, .hang, .appLaunch, .memoryException]
        }
        options.experimental.metrickit.enabledMetricReports = enableMetricKit ? .all : []
        options.experimental.metrickit.hangReportingMode = .flamegraphAttachment
        options.enableMetricKitRawPayload =
            enableMetricKit && !SentrySDKOverrides.MetricKit.disableRawPayloads.boolValue
#endif // !os(tvOS) && !os(watchOS)

        configurePerformanceTracing(options)

#if !os(tvOS) && !os(watchOS) && !os(visionOS)
        configureProfiling(options)
#endif // !os(tvOS) && !os(watchOS) && !os(visionOS)

        options.enableAutoSessionTracking = !SentrySDKOverrides.Session.disableTracking.boolValue
        if let sessionTrackingIntervalMillis = SentrySDKOverrides.Session.trackingIntervalMillis.stringValue {
            options.sessionTrackingIntervalMillis = UInt((sessionTrackingIntervalMillis as NSString).integerValue)
        }

#if !os(macOS) && !os(watchOS)
        options.add(inAppInclude: "iOS_External")

        // the benchmark test starts and stops a custom transaction using a UIButton, and automatic user interaction tracing stops the transaction that begins with that button press after the idle timeout elapses, stopping the profiler (only one profiler runs regardless of the number of concurrent transactions)
        options.enableUserInteractionTracing = !isBenchmarking && !SentrySDKOverrides.UIEventTracking.disableTracing.boolValue

        options.enablePreWarmedAppStartTracing = !isBenchmarking && !SentrySDKOverrides.AppStart.disablePrewarmedTracing.boolValue
        options.enableStandaloneAppStartTracing = SentrySDKOverrides.AppStart.enableStandaloneTracing.boolValue
        options.enableUIViewControllerTracing = !SentrySDKOverrides.UIViewControllerTracing.disable.boolValue
        options.experimental.enableUIViewControllerInitSwizzling = SentrySDKOverrides.UIViewControllerTracing.enableInitSwizzling.boolValue

        // -- Screenshot Options --
        options.attachScreenshot = !SentrySDKOverrides.Screenshot.disableAttachment.boolValue
        options.screenshot.enableViewRendererV2 = !SentrySDKOverrides.Screenshot.disableViewRendererV2.boolValue
        // The fast view renderer is opt-in, therefore it is assumed to be disabled by default.
        options.screenshot.enableFastViewRendering = SentrySDKOverrides.Screenshot.enableFastViewRendering.boolValue
        options.screenshot.maskAllImages = !SentrySDKOverrides.Screenshot.disableMaskAllImages.boolValue
        options.screenshot.maskAllText = !SentrySDKOverrides.Screenshot.disableMaskAllText.boolValue

        options.attachViewHierarchy = !SentrySDKOverrides.ViewHierarchy.disableAttachment.boolValue
#endif // !os(macOS) && !os(watchOS)

        // Benchmarks run the CPU for 15 seconds at full throttle, which can trigger ANRs.
        options.enableAppHangTracking = shouldReportHangEvents
        options.experimental.hangs.enableV3 = shouldReportHangEvents
        options.experimental.hangs.profilingThreshold = .milliseconds(250)
        options.experimental.hangs.profilingSampleInterval = .milliseconds(50)
        options.experimental.hangs.reportingThreshold = .milliseconds(env["--io.sentry.ui-test.hangs.reporting-threshold-ms"].flatMap(Int.init) ?? 1_000)
        options.experimental.hangs.profilingMaxDuration = .milliseconds(env["--io.sentry.ui-test.hangs.profiling-max-duration-ms"].flatMap(Int.init) ?? 10_000)

        // UI tests generate false OOMs
        options.enableWatchdogTerminationTracking = !isUITest && !isBenchmarking && !SentrySDKOverrides.WatchdogTerminations.disableTracking.boolValue

        options.enableAutoPerformanceTracing = !isBenchmarking && !SentrySDKOverrides.Performance.disableAutoTracing.boolValue

        options.enableNetworkTracking = !SentrySDKOverrides.NetworkTracking.disablePerformanceTracking.boolValue
        options.enableCaptureFailedRequests = !SentrySDKOverrides.NetworkTracking.disableFailedRequestTracking.boolValue
        options.enableNetworkBreadcrumbs = !SentrySDKOverrides.NetworkTracking.disableBreadcrumbs.boolValue

        options.enableFileIOTracing = !SentrySDKOverrides.FileIO.disableTracing.boolValue
        options.enableAutoBreadcrumbTracking = !SentrySDKOverrides.Breadcrumbs.disableAutomatic.boolValue
        options.enableCoreDataTracing = !SentrySDKOverrides.CoreData.disableTracing.boolValue
        options.enableSwizzling = !SentrySDKOverrides.Swizzling.disable.boolValue
        options.swizzleClassNameExcludes = SentrySDKWrapper.swizzleClassNameExcludes
        #if canImport(WebKit) && (os(iOS) || os(macOS) || os(visionOS))
        if SentrySDKOverrides.WebView.enableAutomaticTracing.boolValue {
            options.webViewTracing = SentryWebViewTracingOptions(allowedHosts: [SentrySDKWrapper.webViewHost])
        }
        #endif
        options.enableCrashHandler = !SentrySDKOverrides.Crash.disableHandler.boolValue
        // Stitch the calls to Swift async functions into one consecutive stack trace.
        options.swiftAsyncStacktraces = !SentrySDKOverrides.SwiftAsync.disable.boolValue
        options.enablePersistingTracesWhenCrashing =
            !SentrySDKOverrides.Crash.disablePersistingTracesWhenCrashing.boolValue

        options.onLastRunStatusDetermined = { status, crashEvent in
            let eventId = crashEvent?.eventId.sentryIdString ?? "nil"
            print("[Sentry] lastRunStatus: \(status) (event: \(eventId))")
        }
        options.enableTimeToFullDisplayTracing = !SentrySDKOverrides.Performance.disableTimeToFullDisplayTracing.boolValue
        options.failedRequestStatusCodes = [ HttpStatusCodeRange(min: 400, max: 599) ]

    #if targetEnvironment(simulator)
        options.enableSpotlight = !SentrySDKOverrides.Spotlight.disable.boolValue
    #else
        options.enableSpotlight = SentrySDKOverrides.Spotlight.enable.boolValue
    #endif // targetEnvironment(simulator)

        options.beforeBreadcrumbWithHint = { breadcrumb, hint in
            NotificationCenter.default.post(name: .init("io.sentry.newbreadcrumb"), object: breadcrumb)
            Self.logHint(hint, callback: "beforeBreadcrumbWithHint")
            return breadcrumb
        }

        options.initialScope = { scope in
            configureInitialScope(scope: scope, options: options)
        }

#if !os(macOS) && !os(tvOS) && !os(watchOS) && !os(visionOS)
        options.configureUserFeedback = configureFeedback(config:)
#endif // !os(macOS) && !os(tvOS) && !os(watchOS) && !os(visionOS)

        // Integration: Logs
        options.enableLogs = !SentrySDKOverrides.Logs.disable.boolValue

        // Integration: Metrics
        options.enableMetrics = SentrySDKOverrides.Metrics.enable.boolValue
        options.beforeSendMetric = { metric in
            // Modify the metric in the callback
            var modifiedMetric = metric

            // Modify the value of the metric
            if case .counter(let value) = modifiedMetric.value, modifiedMetric.name == "test.metric" {
                modifiedMetric.value = .counter(value + 100)
            }

            // Add a custom attribute to the metric
            modifiedMetric.attributes["custom-attribute"] = .string("some-value")
            modifiedMetric.attributes["custom-attribute-2"] = "some-value-2"

            return modifiedMetric
        }

        options.enableFileManagerSwizzling = !SentrySDKOverrides.FileIO.disableFileManagerSwizzling.boolValue

        // Experimental features
        options.experimental.enableUnhandledCPPExceptionsV2 =
            !SentrySDKOverrides.Crash.disableUnhandledCPPExceptionsV2.boolValue
        options.experimental.enableWatchdogTerminationsV2 =
            !SentrySDKOverrides.WatchdogTerminations.disableV2.boolValue
#if os(macOS) && !SENTRY_NO_UI_FRAMEWORK
        options.enableUncaughtNSExceptionReporting =
            !SentrySDKOverrides.Crash.disableUncaughtNSExceptionReporting.boolValue
#endif
    }

    private func configurePerformanceTracing(_ options: Options) {
        options.tracesSampleRate = 1
        if let sampleRate = SentrySDKOverrides.Performance.sampleRate.floatValue {
            options.tracesSampleRate = NSNumber(value: sampleRate)
        }
        if let samplerValue = SentrySDKOverrides.Performance.samplerValue.floatValue {
            options.tracesSampler = { _ in
                return NSNumber(value: samplerValue)
            }
        }
        if SentrySDKOverrides.Performance.disableTracing.boolValue {
            options.tracesSampleRate = 0
            options.tracesSampler = nil
        }
    }

    func configureInitialScope(scope: Scope, options: Options) -> Scope {
        if let environmentOverride = SentrySDKOverrides.Scope.environment.stringValue {
            scope.setEnvironment(environmentOverride)
        } else if isBenchmarking {
            scope.setEnvironment("benchmarking")
        } else {
#if targetEnvironment(simulator)
            scope.setEnvironment("simulator")
#else
            scope.setEnvironment("device")
#endif // targetEnvironment(simulator)
        }

        scope.setTag(value: "swift", key: "language")

        if let uiTestName = env["--io.sentry.ui-test.test-name"] {
            scope.setTag(value: uiTestName, key: "ui-test-name")
        }

        setTagsForConfiguredOverrides(scope: scope)
        injectGitInformation(scope: scope)

        let user = User(userId: SentrySDKOverrides.Scope.userID.stringValue ?? "1")
        user.email = SentrySDKOverrides.Scope.userEmail.stringValue ?? "tony@example.com"
        user.username = username
        user.name = userFullName
        scope.setUser(user)

        if let path = Bundle.main.path(forResource: "Tongariro", ofType: "jpg") {
            scope.addAttachment(Attachment(path: path, filename: "Tongariro.jpg", contentType: "image/jpeg"))
        }
        let data = Data("hello".utf8)
        scope.addAttachment(Attachment(data: data, filename: "log.txt"))

        scope.setAttribute(value: "\(Bundle.main.bundleIdentifier ?? "")-custom-attribute", key: "custom-attribute-text")
        scope.setAttribute(value: Date().timeIntervalSince1970, key: "custom-attribute-numeric")
        scope.setAttribute(value: true, key: "custom-attribute-boolean")

        return scope
    }

    var userFullName: String {
        let name = SentrySDKOverrides.Scope.userFullName.stringValue ?? NSFullUserName()
        guard !name.isEmpty else {
            return "cocoa developer"
        }
        return name
    }

    var username: String {
        let username = SentrySDKOverrides.Scope.username.stringValue ?? NSUserName()
        guard !username.isEmpty else {
            return (self.env["SIMULATOR_HOST_HOME"] as? NSString)?
                .lastPathComponent ?? "cocoadev"
        }
        return username
    }

    private func setTagsForConfiguredOverrides(scope: Scope) {
        for overrideCategory in SentrySDKOverrides.allCases {
            for flag in overrideCategory.featureFlags {
                let tagKey = cleanTagKey(from: flag.rawValue)

                switch flag.overrideType {
                case .boolean:
                    if flag.boolValue {
                        scope.setTag(value: "true", key: tagKey)
                    }
                case .string:
                    if let stringValue = flag.stringValue, !stringValue.isEmpty {
                        scope.setTag(value: stringValue, key: tagKey)
                    }
                case .float:
                    if let floatValue = flag.floatValue {
                        scope.setTag(value: String(format: "%.2f", floatValue), key: tagKey)
                    }
                }
            }
        }
    }

    private func cleanTagKey(from rawValue: String) -> String {
        return rawValue
            .replacingOccurrences(of: "--io.sentry.", with: "")
            .replacingOccurrences(of: ".", with: "_")
    }

    private static func filterEvent(_ event: Event, hint: Hint, dropHangEvents: Bool, terminateBeforeEnqueue: Bool) -> Event? {
        guard !SentrySDKOverrides.Events.rejectAll.boolValue else { return nil }
        if dropHangEvents || terminateBeforeEnqueue, event.exceptions?.contains(where: { $0.mechanism?.type == "AppHangV3" }) == true {
            guard !dropHangEvents else { return nil }
            if terminateBeforeEnqueue, event.level != .fatal {
                // The recovered episode should be durable before its envelope reaches the transport.
                kill(getpid(), SIGKILL)
            }
        }
        logHint(hint, callback: "beforeSendWithHint")
        return event
    }

    static func logHint(_ hint: Hint, callback: String) {
        if let error = hint.originalError {
            print("[Sentry] [\(callback)] originalError: \(error)")
        }
        if let exception = hint.originalException {
            print("[Sentry] [\(callback)] originalException: \(exception)")
        }
        if !hint.attachments.isEmpty {
            print("[Sentry] [\(callback)] attachments: \(hint.attachments.count)")
        }
        if let source = hint.hintValue(forKey: "source") {
            print("[Sentry] [\(callback)] source: \(source)")
        }
    }
}

#if !os(macOS) && !os(tvOS) && !os(watchOS) && !os(visionOS)
// MARK: User feedback configuration
extension SentrySDKWrapper {
    var layoutOffset: UIOffset { UIOffset(horizontal: 25, vertical: 75) }

    func configureFeedbackWidget(config: SentryUserFeedbackWidgetConfiguration) {
        config.autoInject = false
        config.layoutUIOffset = layoutOffset

        guard !SentrySDKOverrides.Feedback.allDefaults.boolValue else { return }

        if Locale.current.languageCode == "ar" { // arabic
            config.labelText = "﷽"
        } else if Locale.current.languageCode == "ur" { // urdu
            config.labelText = "نستعلیق"
        } else if Locale.current.languageCode == "he" { // hebrew
            config.labelText = "עִבְרִית‎"
        } else if Locale.current.languageCode == "hi" { // Hindi
            config.labelText = "नागरि"
        } else {
            config.labelText = "Report Jank"
        }

        if SentrySDKOverrides.Feedback.noWidgetText.boolValue {
            config.labelText = nil
        }
        config.showIcon = !SentrySDKOverrides.Feedback.noWidgetIcon.boolValue
    }

    func configureFeedbackForm(config: SentryUserFeedbackFormConfiguration) {
        config.useSentryUser = !SentrySDKOverrides.Feedback.noUserInjection.boolValue
        config.formTitle = "Jank Report"
        config.isEmailRequired = SentrySDKOverrides.Feedback.requireEmail.boolValue
        config.isNameRequired = SentrySDKOverrides.Feedback.requireName.boolValue
        config.submitButtonLabel = "Report that jank"
        config.removeScreenshotButtonLabel = "Oof too nsfl"
        config.cancelButtonLabel = "What, me worry?"
        config.messagePlaceholder = "Describe the nature of the jank. Its essence, if you will."
        config.namePlaceholder = "Yo name"
        config.emailPlaceholder = "Yo email"
        config.messageLabel = "Thy complaint"
        config.emailLabel = "Thine email"
        config.nameLabel = "Thy name"
        config.unexpectedErrorText = "Santry doesn't know how to process this error"
        config.validationErrorMessage = { multipleErrors in
            return "You got \(multipleErrors ? "many" : "an" ) error\(multipleErrors ? "s" : "") in this form:"
        }
    }

    func configureFeedbackTheme(config: SentryUserFeedbackThemeConfiguration) {
        let fontFamily: String
        if Locale.current.languageCode == "ar" { // arabic; ar_EG
            fontFamily = "Damascus"
        } else if Locale.current.languageCode == "ur" { // urdu; ur_PK
            fontFamily = "NotoNastaliq"
        } else if Locale.current.languageCode == "he" { // hebrew; he_IL
            fontFamily = "Arial Hebrew"
        } else if Locale.current.languageCode == "hi" { // Hindi; hi_IN
            fontFamily = "DevanagariSangamMN"
        } else {
            fontFamily = "ChalkboardSE-Regular"
        }
        config.fontFamily = fontFamily
        config.outlineStyle = .init(color: .purple)
        config.foreground = .purple
        config.background = .init(red: 0.95, green: 0.9, blue: 0.95, alpha: 1)
        config.submitBackground = .orange
        config.submitForeground = .purple
        config.buttonBackground = .purple
        config.buttonForeground = .white
    }

    func configureFeedback(config: SentryUserFeedbackConfiguration) {
        let shouldConfigureDeprecatedWidget = SentrySDKOverrides.Feedback.disableAutoInject.boolValue
        guard !args.contains(SentrySDKOverrides.Feedback.allDefaults.rawValue) else {
            if shouldConfigureDeprecatedWidget {
                config.configureWidget = configureFeedbackWidget(config:)
            }
            configureHooks(config: config)
            return
        }

        config.animations = !SentrySDKOverrides.Feedback.noAnimations.boolValue
        config.useShakeGesture = !SentrySDKOverrides.Feedback.noShakeGesture.boolValue
        config.showFormForScreenshots = !SentrySDKOverrides.Feedback.noScreenshots.boolValue
        if shouldConfigureDeprecatedWidget {
            config.configureWidget = configureFeedbackWidget(config:)
        }
        config.configureForm = configureFeedbackForm(config:)
        config.configureTheme = configureFeedbackTheme(config:)
        configureHooks(config: config)

        if SentrySDKOverrides.Feedback.useCustomFeedbackButton.boolValue {
            config.customButton = feedbackButton
        }
    }

    func configureHooks(config: SentryUserFeedbackConfiguration) {
        config.onFormOpen = {
            updateHookMarkers(forEvent: "onFormOpen")
        }
        config.onFormClose = {
            updateHookMarkers(forEvent: "onFormClose")
        }
        config.onSubmitSuccess = { info in
            var infoToWriteToFile = info
            if let attachments = info["attachments"] as? [[String: Any]] {
                // Extract data from each attachment dictionary (JSONSerialization crashes _even though_ there's a `try?`, so we'll write the base64 encoding of it)
                let processedAttachments = attachments.compactMap { attachment -> [String: Any]? in
                    var processed = attachment
                    if let data = attachment["data"] as? Data {
                        processed["data"] = data.base64EncodedString()
                    }
                    return processed
                }
                if !processedAttachments.isEmpty {
                    infoToWriteToFile["attachments"] = processedAttachments
                }
            }

            let jsonData = (try? JSONSerialization.data(withJSONObject: infoToWriteToFile, options: .sortedKeys)) ?? Data()
            updateHookMarkers(forEvent: "onSubmitSuccess", with: jsonData.base64EncodedString())
        }
        config.onSubmitError = { error in
            let nserror = error as NSError
            let missingFieldsSorted = (nserror.userInfo["missing_fields"] as? [String])?.sorted().joined(separator: ";") ?? ""
            updateHookMarkers(forEvent: "onSubmitError", with: "\(nserror.domain);\(nserror.code);\(nserror.localizedDescription);\(missingFieldsSorted)")
        }
    }

    func updateHookMarkers(forEvent name: String, with contents: String? = nil) {
        guard let appSupportDirectory = NSSearchPathForDirectoriesInDomains(.applicationSupportDirectory, .userDomainMask, true).first else {
            print("[iOS-Swift] Couldn't retrieve path to application support directory.")
            return
        }

        let fm = FileManager.default
        let dir = "\(appSupportDirectory)/io.sentry/feedback"
        let isDirectory = UnsafeMutablePointer<ObjCBool>.allocate(capacity: 1)
        isDirectory.initialize(to: ObjCBool(false))
        let exists = fm.fileExists(atPath: dir, isDirectory: isDirectory)
        if exists, !isDirectory.pointee.boolValue {
            print("[iOS-Swift] Found a file named \(dir) which is not a directory. Removing it...")
            do {
                try fm.removeItem(atPath: dir)
            } catch {
                print("[iOS-Swift] Couldn't remove existing file \(dir): \(error).")
                return
            }
        } else if !exists {
            do {
                try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
            } catch {
                print("[iOS-Swift] Couldn't create directory structure for user feedback form hook marker files: \(error).")
                return
            }
        }

        createHookFile(path: "\(dir)/\(name)", contents: contents)

        switch name {
        case "onFormOpen": removeHookFile(path: "\(dir)/onFormClose")
        case "onFormClose": removeHookFile(path: "\(dir)/onFormOpen")
        case "onSubmitSuccess": removeHookFile(path: "\(dir)/onSubmitError")
        case "onSubmitError": removeHookFile(path: "\(dir)/onSubmitSuccess")
        default: fatalError("Unexpected marker file name")
        }
    }

    func createHookFile(path: String, contents: String?) {
        if let contents = contents {
            do {
                try contents.write(to: URL(fileURLWithPath: path), atomically: false, encoding: .utf8)
            } catch {
                print("[iOS-Swift] Couldn't write contents into user feedback form hook marker file at \(path).")
            }
        } else if !FileManager.default.createFile(atPath: path, contents: nil) {
            print("[iOS-Swift] Couldn't create user feedback form hook marker file at \(path).")
        } else {
            print("[iOS-Swift] Created user feedback form hook marker file at \(path).")
        }
    }

    func removeHookFile(path: String) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else { return }
        do {
            try fm.removeItem(atPath: path)
        } catch {
            print("[iOS-Swift] Couldn't remove user feedback form hook marker file \(path): \(error).")
        }
    }
}
#endif // !os(macOS) && !os(tvOS) && !os(watchOS) && !os(visionOS)

// MARK: Convenience access to SDK configuration via launch arg / environment variable
extension SentrySDKWrapper {
    public static let defaultDSN = "https://6cc9bae94def43cab8444a99e0031c28@o447951.ingest.sentry.io/5428557"

    var args: [String] {
        return ProcessInfo.processInfo.arguments
    }

    var env: [String: String] {
        return ProcessInfo.processInfo.environment
    }

    /// For testing purposes, we want to be able to change the DSN and store it to disk. In a real app, you shouldn't need this behavior.
    var dsn: String? {
        do {
            if let dsn = env[SentrySDKOverrides.Special.dsn.rawValue] {
                try DSNStorage.shared.saveDSN(dsn: dsn)
            }
            return try DSNStorage.shared.getDSN() ?? SentrySDKWrapper.defaultDSN
        } catch {
            print("[iOS-Swift] Error encountered while reading stored DSN: \(error)")
        }
        return nil
    }

    /// Whether or not profiling benchmarks are being run; this requires disabling certain other features for proper functionality.
    var isBenchmarking: Bool { args.contains("--io.sentry.test.benchmarking") }
    var isUITest: Bool { env[SentrySDKOverrides.Scope.environment.rawValue] == "ui-tests" }
}

// MARK: Profiling configuration
#if !os(tvOS) && !os(watchOS) && !os(visionOS)
extension SentrySDKWrapper {
    func configureProfiling(_ options: Options) {
        if !SentrySDKOverrides.Profiling.disableUIProfiling.boolValue {
            options.configureProfiling = {
                $0.lifecycle = SentrySDKOverrides.Profiling.manualLifecycle.boolValue ? .manual : .trace
                $0.sessionSampleRate = SentrySDKOverrides.Profiling.sessionSampleRate.floatValue ?? 1
                $0.profileAppStarts = !SentrySDKOverrides.Profiling.disableAppStartProfiling.boolValue
            }
        }
    }
}
#endif // !os(tvOS) && !os(watchOS) && !os(visionOS)

// swiftlint:enable file_length function_body_length
