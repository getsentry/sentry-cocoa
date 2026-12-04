// swiftlint:disable file_length function_body_length

#if !SDK_V10
import SentrySwift
#else
import Sentry
#endif
#if SDK_V10
import SentryObjC
#endif // SDK_V10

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

    public func configureDataCollection(_ options: Options) {
#if SDK_V10
        options.dataCollection.userInfo = !SentrySDKOverrides.DataCollection.disableUserInfo.boolValue
        options.dataCollection.cookies = dataCollectionBehavior(
            mode: SentrySDKOverrides.DataCollection.cookiesMode.stringValue,
            terms: SentrySDKOverrides.DataCollection.cookiesTerms.stringValue
        )
        options.dataCollection.httpHeaders.request = dataCollectionBehavior(
            mode: SentrySDKOverrides.DataCollection.httpRequestHeadersMode.stringValue,
            terms: SentrySDKOverrides.DataCollection.httpRequestHeadersTerms.stringValue
        )
        options.dataCollection.httpHeaders.response = dataCollectionBehavior(
            mode: SentrySDKOverrides.DataCollection.httpResponseHeadersMode.stringValue,
            terms: SentrySDKOverrides.DataCollection.httpResponseHeadersTerms.stringValue
        )
        if SentrySDKOverrides.Special.disableEverything.boolValue {
            options.dataCollection.httpBodies = []
        } else if let httpBodies = SentrySDKOverrides.DataCollection.httpBodies.stringValue {
            options.dataCollection.httpBodies = dataCollectionHttpBodies(commaSeparatedValues(httpBodies))
        }
        options.dataCollection.urlQueryParams = dataCollectionBehavior(
            mode: SentrySDKOverrides.DataCollection.urlQueryParamsMode.stringValue,
            terms: SentrySDKOverrides.DataCollection.urlQueryParamsTerms.stringValue
        )
#endif // SDK_V10
    }

#if SDK_V10
    public func configureDataCollection(_ options: SentryObjCOptions) {
        options.dataCollection.userInfo = !SentrySDKOverrides.DataCollection.disableUserInfo.boolValue
        options.dataCollection.cookies = objcDataCollectionBehavior(
            mode: SentrySDKOverrides.DataCollection.cookiesMode.stringValue,
            terms: SentrySDKOverrides.DataCollection.cookiesTerms.stringValue
        )
        options.dataCollection.httpHeaders.request = objcDataCollectionBehavior(
            mode: SentrySDKOverrides.DataCollection.httpRequestHeadersMode.stringValue,
            terms: SentrySDKOverrides.DataCollection.httpRequestHeadersTerms.stringValue
        )
        options.dataCollection.httpHeaders.response = objcDataCollectionBehavior(
            mode: SentrySDKOverrides.DataCollection.httpResponseHeadersMode.stringValue,
            terms: SentrySDKOverrides.DataCollection.httpResponseHeadersTerms.stringValue
        )
        if SentrySDKOverrides.Special.disableEverything.boolValue {
            options.dataCollection.httpBodies = []
        } else if let httpBodies = SentrySDKOverrides.DataCollection.httpBodies.stringValue {
            options.dataCollection.httpBodies = SentryObjCDataCollectionHttpBodyType(
                rawValue: UInt(dataCollectionHttpBodies(commaSeparatedValues(httpBodies)).rawValue)
            )
        }
        options.dataCollection.urlQueryParams = objcDataCollectionBehavior(
            mode: SentrySDKOverrides.DataCollection.urlQueryParamsMode.stringValue,
            terms: SentrySDKOverrides.DataCollection.urlQueryParamsTerms.stringValue
        )
    }

    private func objcDataCollectionBehavior(
        mode: String?,
        terms: String?
    ) -> SentryObjCDataCollectionKeyValueCollectionBehavior {
        guard !SentrySDKOverrides.Special.disableEverything.boolValue else {
            return .off()
        }
        let values = commaSeparatedValues(terms)
        switch mode {
        case "off": return .off()
        case "allowList": return .allowList(withTerms: values)
        case "denyList", nil: return values.isEmpty ? .denyList() : .denyList(withTerms: values)
        default: return .denyList()
        }
    }

    private func dataCollectionBehavior(
        mode: String?,
        terms: String?
    ) -> SentryDataCollection.KeyValueCollectionBehavior {
        guard !SentrySDKOverrides.Special.disableEverything.boolValue else { return .off }
        let values = commaSeparatedValues(terms)
        switch mode {
        case "off": return .off
        case "allowList": return .allowList(terms: values)
        case "denyList", nil: return .denyList(terms: values)
        default: return .denyList()
        }
    }

    private func dataCollectionHttpBodies(_ values: [String]) -> SentryDataCollection.HttpBodyType {
        values.reduce(into: []) { result, value in
            switch value {
            case "incomingRequest": result.insert(.incomingRequest)
            case "outgoingRequest": result.insert(.outgoingRequest)
            case "incomingResponse": result.insert(.incomingResponse)
            case "outgoingResponse": result.insert(.outgoingResponse)
            default: break
            }
        }
    }

    private func commaSeparatedValues(_ value: String?) -> [String] {
        value?
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty } ?? []
    }
#endif // SDK_V10

    func configureSentryOptions(options: Options) {
        options.dsn = dsn
        configureDataCollection(options)
        if let sampleRate = SentrySDKOverrides.Events.sampleRate.floatValue {
            options.sampleRate = NSNumber(value: sampleRate)
        }
        options.attachAllThreads = SentrySDKOverrides.Events.attachAllThreads.boolValue
        options.beforeSendWithHint = { event, hint in
            guard !SentrySDKOverrides.Events.rejectAll.boolValue else { return nil }
            Self.logHint(hint, callback: "beforeSendWithHint")
            return event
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
            #if SDK_V10
            options.sessionReplay = SentryReplayOptions(
                sessionSampleRate: SentrySDKOverrides.Replay.sessionSampleRate.floatValue ?? 0,
                onErrorSampleRate: SentrySDKOverrides.Replay.onErrorSampleRate.floatValue ?? 1,
                enableViewRendererV2: !SentrySDKOverrides.Replay.disableViewRendererV2.boolValue,
                // Disable the fast view rendering, because we noticed parts (like the tab bar) are not rendered correctly
                enableFastViewRendering: SentrySDKOverrides.Replay.enableFastViewRendering.boolValue
            )
            #else
            options.sessionReplay = SentryReplayOptions(
                sessionSampleRate: SentrySDKOverrides.Replay.sessionSampleRate.floatValue ?? 0,
                onErrorSampleRate: SentrySDKOverrides.Replay.onErrorSampleRate.floatValue ?? 1,
                maskAllText: !SentrySDKOverrides.Replay.disableMaskAllText.boolValue,
                maskAllImages: !SentrySDKOverrides.Replay.disableMaskAllImages.boolValue,
                enableViewRendererV2: !SentrySDKOverrides.Replay.disableViewRendererV2.boolValue,
                // Disable the fast view rendering, because we noticed parts (like the tab bar) are not rendered correctly
                enableFastViewRendering: SentrySDKOverrides.Replay.enableFastViewRendering.boolValue
            )
            #endif // SDK_V10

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
#if SDK_V10
        if enableMetricKit {
            // Memory exceptions aren't captured by default, because watchdog termination tracking
            // reports them too. Capture both to compare them.
            options.experimental.metrickit.enabledDiagnosticReports.insert(.memoryException)
        } else {
            options.experimental.metrickit.enabledDiagnosticReports = []
        }
#else
        if enableMetricKit {
            // Unlike enableMetricKit, the report set also captures app launch and memory exception
            // diagnostics.
            options.experimental.metrickit.enabledDiagnosticReports = [.cpuException, .diskWriteException, .hang, .appLaunch, .memoryException]
        }
#endif // SDK_V10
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
#if !SDK_V10
        options.enableStandaloneAppStartTracing = SentrySDKOverrides.AppStart.enableStandaloneTracing.boolValue
#endif // !SDK_V10
        options.enableUIViewControllerTracing = !SentrySDKOverrides.UIViewControllerTracing.disable.boolValue
        options.experimental.enableUIViewControllerInitSwizzling = SentrySDKOverrides.UIViewControllerTracing.enableInitSwizzling.boolValue

        // -- Screenshot Options --
        options.attachScreenshot = !SentrySDKOverrides.Screenshot.disableAttachment.boolValue
        options.screenshot.enableViewRendererV2 = !SentrySDKOverrides.Screenshot.disableViewRendererV2.boolValue
        // The fast view renderer is opt-in, therefore it is assumed to be disabled by default.
        options.screenshot.enableFastViewRendering = SentrySDKOverrides.Screenshot.enableFastViewRendering.boolValue
        #if SDK_V10
        options.privacy.maskAllImages = !SentrySDKOverrides.Screenshot.disableMaskAllImages.boolValue && !SentrySDKOverrides.Replay.disableMaskAllImages.boolValue
        options.privacy.maskAllText = !SentrySDKOverrides.Screenshot.disableMaskAllText.boolValue && !SentrySDKOverrides.Replay.disableMaskAllText.boolValue
        #else
        options.screenshot.maskAllImages = !SentrySDKOverrides.Screenshot.disableMaskAllImages.boolValue
        options.screenshot.maskAllText = !SentrySDKOverrides.Screenshot.disableMaskAllText.boolValue
        #endif // SDK_V10

        options.attachViewHierarchy = !SentrySDKOverrides.ViewHierarchy.disableAttachment.boolValue
#endif // !os(macOS) && !os(watchOS)

        let shouldReportHangEvents = !isBenchmarking && !SentrySDKOverrides.AppHangs.disableTracking.boolValue
        #if !SDK_V10
        // Benchmarks run the CPU for 15 seconds at full throttle, which can trigger ANRs.
        options.enableAppHangTracking = shouldReportHangEvents
        options.experimental.hangs.enableV3 = shouldReportHangEvents
        #endif // !SDK_V10
        options.experimental.hangs.profilingThreshold = .milliseconds(250)
        options.experimental.hangs.profilingSampleInterval = .milliseconds(50)
        options.experimental.hangs.reportingThreshold = .seconds(1)
        options.experimental.hangs.profilingMaxDuration = .seconds(10)
        let shouldSendHang = shouldReportHangEvents && !args.contains("--io.sentry.app-hangs.drop-events")
        options.experimental.hangs.beforeSendHang = { event, _ in
            shouldSendHang ? event : nil
        }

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
        #if !SDK_V10
        options.enableLogs = !SentrySDKOverrides.Logs.disable.boolValue
        #endif // !SDK_V10

        // Integration: Metrics
        #if !SDK_V10
        options.enableMetrics = SentrySDKOverrides.Metrics.enable.boolValue
        #endif // !SDK_V10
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

        #if SDK_V10
        options.enableUnhandledCPPExceptionsV2 =
            !SentrySDKOverrides.Crash.disableUnhandledCPPExceptionsV2.boolValue
        #else
        // Experimental features
        options.experimental.enableUnhandledCPPExceptionsV2 =
            !SentrySDKOverrides.Crash.disableUnhandledCPPExceptionsV2.boolValue
        #endif // SDK_V10
        #if !SDK_V10
        options.experimental.enableWatchdogTerminationsV2 =
            !SentrySDKOverrides.WatchdogTerminations.disableV2.boolValue
        #endif // !SDK_V10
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

#if !SDK_V10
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
#endif // !SDK_V10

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
#if !SDK_V10
            if shouldConfigureDeprecatedWidget {
                config.configureWidget = configureFeedbackWidget(config:)
            }
#endif // !SDK_V10
            configureHooks(config: config)
            return
        }

        config.animations = !SentrySDKOverrides.Feedback.noAnimations.boolValue
        config.useShakeGesture = !SentrySDKOverrides.Feedback.noShakeGesture.boolValue
        config.showFormForScreenshots = !SentrySDKOverrides.Feedback.noScreenshots.boolValue
#if !SDK_V10
        if shouldConfigureDeprecatedWidget {
            config.configureWidget = configureFeedbackWidget(config:)
        }
#endif // !SDK_V10
        config.configureForm = configureFeedbackForm(config:)
        config.configureTheme = configureFeedbackTheme(config:)
        configureHooks(config: config)

#if !SDK_V10
        if SentrySDKOverrides.Feedback.useCustomFeedbackButton.boolValue {
            config.customButton = feedbackButton
        }
#endif // !SDK_V10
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

/// ObjC-facing hook so sample AppDelegates can apply override-driven data collection.
/// Always compiled so `@import SentrySampleShared` exposes the class even when the
/// generated Swift header cannot import `SentryObjCOptions`.
@objcMembers public final class SentrySampleDataCollectionConfiguration: NSObject {
#if SDK_V10
    @objc(configureWithOptions:)
    public static func configure(options: Options) {
        SentrySDKWrapper.shared.configureDataCollection(options)
    }
#endif // SDK_V10

    @objc(configureWithObjCOptions:)
    public static func configure(objcOptions: AnyObject) {
#if SDK_V10
        guard let options = objcOptions as? SentryObjCOptions else { return }
        SentrySDKWrapper.shared.configureDataCollection(options)
#endif // SDK_V10
    }
}

// swiftlint:enable file_length function_body_length
