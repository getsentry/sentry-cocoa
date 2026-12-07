// swiftlint:disable type_body_length file_length
internal import _SentryPrivate

#if DEBUG // Test support.
protocol SentryNetworkTrackerProtocol: AnyObject {
    func enableNetworkTracking()
    func enableNetworkBreadcrumbs()
    func enableCaptureFailedRequests()
    func enableGraphQLOperationTracking()
    func disable()

    var isNetworkTrackingEnabled: Bool { get }
    var isNetworkBreadcrumbEnabled: Bool { get }
    var isCaptureFailedRequestsEnabled: Bool { get }
    var isGraphQLOperationTrackingEnabled: Bool { get }

    func urlSessionTaskResume(_ sessionTask: URLSessionTask)
    func urlSessionTask(_ sessionTask: URLSessionTask, setState newState: URLSessionTask.State)
    func urlSessionTaskCompleted(_ sessionTask: URLSessionTask, error: Error?)
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
    func captureResponseDetails(_ data: Data, response: URLResponse, request requestURL: URL, task: URLSessionTask)
#endif
}

extension SentryDefaultNetworkTracker: SentryNetworkTrackerProtocol {}

typealias SentryDefaultNetworkTrackerDependencies = CurrentDateProvider & HubProvider & ThreadInspectorProvider
#else
typealias SentryNetworkTrackerProtocol = SentryDefaultNetworkTracker<SentryDependencyContainer>
typealias SentryDefaultNetworkTrackerDependencies = SentryDependencyContainer
#endif

/// Network tracking has historically been sensitive to older iOS runtime behavior. Unit tests do
/// not run on every supported iOS version. See the decision log for context:
/// https://github.com/getsentry/sentry-cocoa/blob/main/develop-docs/README.md
/// Evaluate changes for older-runtime impact and add UI tests when behavior could differ.
final class SentryDefaultNetworkTracker<Dependencies: SentryDefaultNetworkTrackerDependencies> {
    // MARK: - State

    private let dateProvider: SentryCurrentDateProvider
    private let hub: Hub
    private let threadInspector: SentryThreadInspector

    // All network tracker feature flags share a single synchronization boundary so that hot paths
    // observing several flags read one consistent snapshot, and disable() resets the whole set
    // atomically. See https://github.com/getsentry/sentry-cocoa/issues/8592.
    private struct NetworkTrackerState {
        var isNetworkTrackingEnabled = false
        var isNetworkBreadcrumbEnabled = false
        var isCaptureFailedRequestsEnabled = false
        var isGraphQLOperationTrackingEnabled = false
    }

    private let state = SentryMutex(NetworkTrackerState())

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
    private struct NetworkDetailConfiguration {
        let configurationID: UUID = UUID()
        let allowUrls: [SentryUrlMatcher]
        let denyUrls: [SentryUrlMatcher]
        let hasAllowUrls: Bool

        init(options: Options?) {
            if let options {
                let snapshot = options.sessionReplay.networkDetailUrlPatternsSnapshot()
                self.allowUrls = snapshot.allowUrls
                self.denyUrls = snapshot.denyUrls
                self.hasAllowUrls = !snapshot.allowUrls.isEmpty
            } else {
                self.allowUrls = []
                self.denyUrls = []
                self.hasAllowUrls = false
            }
        }

        func isCaptureEnabled(for urlString: String) -> Bool {
            guard hasAllowUrls else {
                return false
            }
            if matches(url: urlString, against: denyUrls) {
                return false
            }
            return matches(url: urlString, against: allowUrls)
        }

        private func matches(url: String, against matchers: [SentryUrlMatcher]) -> Bool {
            matchers.contains { $0.matches(url: url) }
        }
    }

    private let networkDetailConfiguration: NetworkDetailConfiguration
#endif

    // MARK: - Initializers

    init(options: Options?, dependencies: Dependencies) {
        self.dateProvider = dependencies.dateProvider
        self.hub = dependencies.hub
        self.threadInspector = dependencies.threadInspector
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        self.networkDetailConfiguration = NetworkDetailConfiguration(options: options)
#endif
    }

    // MARK: - Public API

    func enableNetworkTracking() {
        state.withLock { $0.isNetworkTrackingEnabled = true }
    }

    func enableNetworkBreadcrumbs() {
        state.withLock { $0.isNetworkBreadcrumbEnabled = true }
    }

    func enableCaptureFailedRequests() {
        state.withLock { $0.isCaptureFailedRequestsEnabled = true }
    }

    func enableGraphQLOperationTracking() {
        state.withLock { $0.isGraphQLOperationTrackingEnabled = true }
    }

    func disable() {
        state.withLock { state in
            state.isNetworkTrackingEnabled = false
            state.isNetworkBreadcrumbEnabled = false
            state.isCaptureFailedRequestsEnabled = false
            state.isGraphQLOperationTrackingEnabled = false
        }
    }

    var isNetworkTrackingEnabled: Bool {
        state.withLock { $0.isNetworkTrackingEnabled }
    }

    var isNetworkBreadcrumbEnabled: Bool {
        state.withLock { $0.isNetworkBreadcrumbEnabled }
    }

    var isCaptureFailedRequestsEnabled: Bool {
        state.withLock { $0.isCaptureFailedRequestsEnabled }
    }

    var isGraphQLOperationTrackingEnabled: Bool {
        state.withLock { $0.isGraphQLOperationTrackingEnabled }
    }

    // MARK: - URL Session Handling

    // swiftlint:disable cyclomatic_complexity function_body_length
    func urlSessionTaskResume(_ sessionTask: URLSessionTask) {
        let sessionState = sessionTask.state
        if sessionState == .completed || sessionState == .canceling {
            return
        }

        guard isTaskSupported(sessionTask) else {
            return
        }

        // No options set means the SDK is not enabled
        guard let options = hub.currentOptions else {
            return
        }

        // Snapshot currentRequest once — the property is volatile and can return a freed
        // object if the task completes on another thread between repeated accesses.
        // Read the task's requests through SentryURLRequestWrapper, never through
        // `sessionTask.originalRequest`/`currentRequest`: bridging them to `URLRequest` copies the
        // request, which can crash when another thread writes into it (#9307).
        guard let currentRequest = SentryURLRequestWrapper(currentRequestOf: sessionTask),
              let url = currentRequest.url else {
            return
        }

        if options.experimental.enableNewURLLoaderSwizzling,
           isNewLoaderTask(sessionTask), !sessionTask.usesNewLoaderCompletionHandler {
            return
        }

        // Don't measure requests to Sentry's backend
        if isSentryRequestOnResume(url, options: options) {
            return
        }

        let featureState = state.withLock { $0 }

        let isUntracked = sessionTask.withNetworkTrackerState { state in
            guard case .idle = state.spanState else {
                return false
            }
            return true
        }
        if isUntracked {
            let isDuplicate = isDuplicateTask(currentRequest, currentSpan: hub.scope.span)
            sessionTask.withNetworkTrackerState { $0.isDuplicate = isDuplicate }
            if isDuplicate {
                return
            }
        }

        // Register the request start date only on first resume so suspend/resume cycles preserve it.
        if featureState.isNetworkBreadcrumbEnabled {
            let startDate = dateProvider.date()
            sessionTask.withNetworkTrackerState {
                if $0.startDate == nil {
                    $0.startDate = startDate
                }
            }
        }

        guard featureState.isNetworkTrackingEnabled else {
            addTraceWithoutTransaction(to: sessionTask)
            return
        }

        let safeUrl = UrlSanitized(URL: url, options: options.dataCollection)

        let shouldCreateSpan = sessionTask.withNetworkTrackerState { state in
            guard case .idle = state.spanState else {
                return false
            }
            state.spanState = .creating
            return true
        }
        guard shouldCreateSpan else {
            return
        }

        let currentSpan = hub.scope.span
        var networkSpan: Span?

        if let currentSpan {
            // Span descriptions exclude query strings and fragments. See
            // https://develop.sentry.dev/sdk/foundations/client/data-collection/#urls
            let descriptionUrl = safeUrl.sanitizedBaseUrl

            networkSpan = currentSpan.startChild(
                operation: SentrySpanOperationNetworkRequestOperation,
                description: String(
                    format: "%@ %@",
                    currentRequest.httpMethod ?? "(null)",
                    descriptionUrl ?? "(null)"
                )
            )
            networkSpan?.origin = SentryTraceOriginAutoHttpNSURLSession
            networkSpan?.setData(value: currentRequest.httpMethod, key: "http.request.method")
            networkSpan?.setData(value: safeUrl.sanitizedUrl, key: "url")
            networkSpan?.setData(value: "fetch", key: "type")

            if let queryItems = safeUrl.queryItems, !queryItems.isEmpty {
                networkSpan?.setData(value: safeUrl.query, key: "http.query")
            }
            if let fragment = safeUrl.fragment {
                networkSpan?.setData(value: fragment, key: "http.fragment")
            }

            // Safe: reading the whole dictionary, not a case-sensitive single-header lookup.
            // swiftlint:disable avoid_all_header_fields
            if let headers = currentRequest.allHTTPHeaderFields {
                // swiftlint:enable avoid_all_header_fields
                let sanitized = HTTPHeaderSanitizer.sanitizeRequestHeaders(
                    headers,
                    options: options.dataCollection
                )

                let aggregatedHeaders = sanitized.headers.reduce(into: [String: [String]]()) { result, entry in
                    result[entry.key.lowercased(), default: []].append(entry.value)
                }

                for (name, values) in aggregatedHeaders {
                    networkSpan?.setData(
                        value: values,
                        key: "http.request.header.\(name)"
                    )
                }
            }
        }

        // We only create a span if there is a transaction in the scope,
        // otherwise we have nothing else to do here.
        guard let networkSpan, !(networkSpan is SentryNoOpSpan) else {
            SentrySDKLog.debug("No transaction bound to scope. Won't track network operation.")
            addTraceWithoutTransaction(to: sessionTask)
            sessionTask.withNetworkTrackerState { state in
                switch state.spanState {
                case .creating:
                    state.spanState = .idle
                case .completionPending:
                    state.spanState = .completed
                default:
                    break
                }
            }
            return
        }

        let baggage = SentryTracer.getTracer(currentSpan)?.traceContext?.toBaggage()
        SentryTracePropagation.addBaggageHeader(
            baggage,
            traceHeader: networkSpan.toTraceHeader(),
            propagateTraceparent: options.enablePropagateTraceparent,
            tracePropagationTargets: options.tracePropagationTargets,
            toRequest: sessionTask
        )

        SentrySDKLog.debug("SentryNetworkTracker automatically started HTTP span for sessionTask: \(networkSpan.description)")
        let pendingCompletion = sessionTask.withNetworkTrackerState { state -> URLSessionTaskNetworkTrackerState.SpanCompletion? in
            switch state.spanState {
            case .creating:
                state.spanState = .active(networkSpan)
                return nil
            case .completionPending(let completion):
                state.spanState = .completed
                return completion
            default:
                return nil
            }
        }
        if let pendingCompletion {
            finish(networkSpan, with: pendingCompletion)
        }
    }

    func urlSessionTask(_ sessionTask: URLSessionTask, setState newState: URLSessionTask.State) {
        completeURLSessionTask(
            sessionTask,
            state: newState,
            error: sessionTask.error,
            captureRequest: sessionTask.state == .running || sessionTask.state == .suspended
        )
    }

    func urlSessionTaskCompleted(_ sessionTask: URLSessionTask, error: Error?) {
        guard hub.currentOptions?.experimental.enableNewURLLoaderSwizzling == true else {
            return
        }
        completeURLSessionTask(
            sessionTask,
            state: (error as? URLError)?.code == .cancelled ? .canceling : .completed,
            error: error,
            captureRequest: true
        )
    }

    private func completeURLSessionTask(
        _ sessionTask: URLSessionTask,
        state newState: URLSessionTask.State,
        error: Error?,
        captureRequest: Bool
    ) {
        let featureState = state.withLock { $0 }
        if !featureState.isNetworkTrackingEnabled
            && !featureState.isNetworkBreadcrumbEnabled
            && !featureState.isCaptureFailedRequestsEnabled {
            return
        }

        guard isTaskSupported(sessionTask), let options = hub.currentOptions else {
            return
        }

        guard !sessionTask.withNetworkTrackerState({ $0.isDuplicate }) else {
            return
        }

        #if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        if let urlString = SentryURLRequestWrapper(originalRequestOf: sessionTask)?.url?.absoluteString,
           isNetworkDetailCaptureEnabled(
               for: urlString,
               task: sessionTask
           ) {
            captureRequestDetails(
                for: sessionTask,
                networkCaptureBodies: options.sessionReplay.networkCaptureBodies,
                networkRequestHeaders: options.sessionReplay.networkRequestHeaders
            )
        }
        #endif

        // Suspended is not a terminal state because the task may be resumed or cancelled later.
        if newState == .running || newState == .suspended {
            return
        }

        guard let currentRequest = SentryURLRequestWrapper(currentRequestOf: sessionTask),
              let url = currentRequest.url else {
            return
        }

        // Don't measure requests to Sentry's backend.
        if isSentryRequestOnStateChange(url, options: options) {
            return
        }

        let responseStatusCode = urlResponseStatusCode(sessionTask.response)
        let completion = URLSessionTaskNetworkTrackerState.SpanCompletion(
            status: status(for: sessionTask, state: newState, error: error),
            responseStatusCode: responseStatusCode == -1 ? nil : responseStatusCode,
            responseHeaders: sanitizedResponseHeaders(
                from: sessionTask.response,
                options: options
            )
        )

        // We'll just go through once
        let networkSpan = sessionTask.withNetworkTrackerState { state -> Span? in
            switch state.spanState {
            case .active(let span):
                state.spanState = .completed
                return span
            case .creating:
                state.spanState = .completionPending(completion)
                return nil
            case .idle:
                state.spanState = .completed
                return nil
            case .completionPending, .completed:
                return nil
            }
        }

        // Capture breadcrumbs, failed requests, and response status codes on the first terminal
        // transition. Because our swizzle runs before the original setState:, sessionTask.state
        // still reflects the previous state. We check for Running and Suspended to cover:
        //   - running → completed/canceling (normal completion or cancellation)
        //   - suspended → canceling (task cancelled while suspended)
        if captureRequest {
            captureFailedRequest(
                for: sessionTask,
                currentRequest: currentRequest,
                options: options,
                featureState: featureState
            )
            addBreadcrumb(
                for: sessionTask,
                currentRequest: currentRequest,
                options: options,
                featureState: featureState
            )
        }

        if let networkSpan {
            finish(networkSpan, with: completion)
        }
    }

    #if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
    func captureResponseDetails(_ data: Data, response: URLResponse, request requestURL: URL, task: URLSessionTask) {
        let urlString = requestURL.absoluteString
        guard let options = hub.currentOptions,
              isNetworkDetailCaptureEnabled(
                  for: urlString,
                  task: task
              ) else {
            return
        }

        if options.experimental.enableNewURLLoaderSwizzling {
            // New-loader tasks have no setState: hook to initialize details before this callback.
            captureRequestDetails(
                for: task,
                networkCaptureBodies: options.sessionReplay.networkCaptureBodies,
                networkRequestHeaders: options.sessionReplay.networkRequestHeaders
            )
        }

        guard let details = task.networkDetails else {
            SentrySDKLog.warning("[NetworkCapture] No SentryReplayNetworkDetails found for \(urlString) - skipping response capture")
            return
        }

        let httpResponse = response as? HTTPURLResponse
        let statusCode = httpResponse?.statusCode ?? 0
        // swiftlint:disable avoid_all_header_fields
        // Safe: reading the whole dictionary, not a case-sensitive lookup.
        let allHeaders = httpResponse?.allHeaderFields.reduce(into: [String: Any]()) { result, entry in
            guard let key = entry.key as? String else {
                return
            }
            result[key] = entry.value
        }
        // swiftlint:enable avoid_all_header_fields
        let contentType = httpResponse?.value(forHTTPHeaderFieldCaseInsensitive: "content-type")
        let bodyData = options.sessionReplay.networkCaptureBodies && !data.isEmpty ? data : nil

        details.setResponse(
            statusCode: statusCode,
            size: NSNumber(value: data.count),
            bodyData: bodyData,
            contentType: contentType,
            allHeaders: allHeaders,
            configuredHeaders: options.sessionReplay.networkResponseHeaders
        )
    }
    #endif

    // MARK: - Failed requests

    private func captureFailedRequest(
        for sessionTask: URLSessionTask,
        currentRequest: SentryURLRequestWrapper,
        options: Options,
        featureState: NetworkTrackerState
    ) {
        guard featureState.isCaptureFailedRequestsEnabled else {
            SentrySDKLog.debug("captureFailedRequestsEnabled is disabled, not capturing HTTP Client errors.")
            return
        }

        guard let response = sessionTask.response else {
            SentrySDKLog.debug("Request or Response are null, not capturing HTTP Client errors.")
            return
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            SentrySDKLog.debug("Response isn't a known type, not capturing HTTP Client errors.")
            return
        }

        guard containsStatusCode(httpResponse.statusCode, options: options) else {
            SentrySDKLog.debug("Response status code isn't within the allowed ranges, not capturing HTTP Client errors.")
            return
        }

        guard let requestURL = currentRequest.url,
              SentryTracePropagation.isTargetMatch(requestURL, withTargets: options.failedRequestTargets) else {
            SentrySDKLog.debug("Request url isn't within the request targets, not capturing HTTP Client errors.")
            return
        }

        let message = "HTTP Client Error with status code: \(httpResponse.statusCode)"
        let event = Event(level: .error)

        // sessionTask.error isn't used because this reports requests considered failed based on
        // their HTTP status code, not network errors.
        let exception = Exception(value: message, type: "HTTPClientError")
        exception.mechanism = Mechanism(type: "HTTPClientError")

        if let thread = threadInspector.getCurrentThreads().first(where: { $0.current?.boolValue == true }) {
            thread.stacktrace?.snapshot = true
            exception.stacktrace = thread.stacktrace
        }

        let request = SentryRequest()
        let sanitizedURL = UrlSanitized(URL: requestURL, options: options.dataCollection)

        request.url = sanitizedURL.sanitizedUrl
        request.method = currentRequest.httpMethod
        request.fragment = sanitizedURL.fragment
        request.queryString = sanitizedURL.query
        request.bodySize = NSNumber(value: sessionTask.countOfBytesSent)
        // Safe: reading the whole dictionary, not a case-sensitive single-header lookup.
        // swiftlint:disable avoid_all_header_fields
        if let headers = currentRequest.allHTTPHeaderFields {
            // swiftlint:enable avoid_all_header_fields
            let sanitizedHeaders = HTTPHeaderSanitizer.sanitizeRequestHeaders(
                headers,
                options: options.dataCollection
            )
            if options.dataCollection.httpHeaders.request != .off {
                request.headers = sanitizedHeaders.headers
            }
            request.cookies = sanitizedHeaders.cookies
        }

        event.exceptions = [exception]
        event.request = request

        var responseContext: [String: Any] = ["status_code": httpResponse.statusCode]
        // Safe: reading the whole dictionary, not a case-sensitive single-header lookup.
        // swiftlint:disable avoid_all_header_fields
        let responseHeaders = httpResponse.allHeaderFields.reduce(into: [String: String]()) { result, entry in
            guard let key = entry.key as? String, let value = entry.value as? String else {
                return
            }
            result[key] = value
        }
        // swiftlint:enable avoid_all_header_fields
        let sanitizedHeaders = HTTPHeaderSanitizer.sanitizeResponseHeaders(
            responseHeaders,
            options: options.dataCollection
        )
        if options.dataCollection.httpHeaders.response != .off {
            responseContext["headers"] = sanitizedHeaders.headers
        }
        responseContext["cookies"] = sanitizedHeaders.cookies
        if sessionTask.countOfBytesReceived != 0 {
            responseContext["body_size"] = sessionTask.countOfBytesReceived
        }

        var context: [String: Any] = ["response": responseContext]
        if featureState.isGraphQLOperationTrackingEnabled,
           let operationName = URLSessionTaskHelper.getGraphQLOperationName(from: sessionTask) {
            context["graphql"] = ["operation_name": operationName]
        }
        event.storeContext(context)

        let hint = Hint()
        // Don't assign `currentRequest.request`: reading it copies the task's request (#9307).
        hint.setURLRequest(currentRequest)
        if let httpResponse = sessionTask.response as? HTTPURLResponse {
            hint.httpResponse = httpResponse
        }
        _ = hub.captureErrorEvent(event: event, hint: hint)
    }

    private func containsStatusCode(_ statusCode: Int, options: Options) -> Bool {
        options.failedRequestStatusCodes.contains {
            statusCode >= $0.min && statusCode <= $0.max
        }
    }

    // MARK: - Breadcrumbs

    // swiftlint:disable:next function_body_length
    private func addBreadcrumb(
        for sessionTask: URLSessionTask,
        currentRequest: SentryURLRequestWrapper,
        options: Options,
        featureState: NetworkTrackerState
    ) {
        guard featureState.isNetworkBreadcrumbEnabled else {
            return
        }

        guard let requestURL = currentRequest.url else {
            return
        }

        let shouldAddBreadcrumb = sessionTask.withNetworkTrackerState { state in
            guard !state.hasBreadcrumb else {
                return false
            }
            state.hasBreadcrumb = true
            return true
        }
        guard shouldAddBreadcrumb else {
            return
        }

        let responseStatusCode = urlResponseStatusCode(sessionTask.response)
        let level = breadcrumbLevel(for: sessionTask, responseStatusCode: responseStatusCode)

        let urlComponents = UrlSanitized(URL: requestURL, options: options.dataCollection)

        var data: [String: Any] = [
            "request_body_size": sessionTask.countOfBytesSent,
            "response_body_size": sessionTask.countOfBytesReceived
        ]
        data["url"] = urlComponents.sanitizedUrl
        data["method"] = currentRequest.httpMethod

        if let requestStart = sessionTask.startDate {
            data["request_start"] = requestStart
        }

        if responseStatusCode != -1 {
            data["status_code"] = responseStatusCode
            data["reason"] = HTTPURLResponse.localizedString(forStatusCode: responseStatusCode)

            if featureState.isGraphQLOperationTrackingEnabled,
               let operationName = URLSessionTaskHelper.getGraphQLOperationName(from: sessionTask) {
                data["graphql_operation_name"] = operationName
            }
        }

        if let query = urlComponents.query {
            data["http.query"] = query
        }
        if let fragment = urlComponents.fragment {
            data["http.fragment"] = fragment
        }

        #if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        // Store the raw object. SentrySRDefaultBreadcrumbConverter serializes it when read.
        if let networkDetails = sessionTask.networkDetails {
            data[SentryReplayNetworkDetails.replayNetworkDetailsKey] = networkDetails
        }
        #endif

        let breadcrumb = Breadcrumb(level: level, category: "http", data: data)
        breadcrumb.type = "http"

        let hint = Hint()
        // Don't assign `currentRequest.request`: reading it copies the task's request (#9307).
        hint.setURLRequest(currentRequest)
        if let httpResponse = sessionTask.response as? HTTPURLResponse {
            hint.httpResponse = httpResponse
        }
        SentrySDKInternal.add(breadcrumb, withHint: hint)
    }

    // MARK: - Span status

    private func finish(
        _ span: Span,
        with completion: URLSessionTaskNetworkTrackerState.SpanCompletion
    ) {
        if let responseStatusCode = completion.responseStatusCode {
            span.setData(value: responseStatusCode, key: "http.response.status_code")
        }
        for (headerName, headerValues) in completion.responseHeaders {
            span.setData(
                value: headerValues,
                key: "http.response.header.\(headerName)"
            )
        }
        span.finish(status: completion.status)
        SentrySDKLog.debug("SentryNetworkTracker finished HTTP span for sessionTask")
    }

    private func sanitizedResponseHeaders(
        from response: URLResponse?,
        options: Options
    ) -> [String: [String]] {
        guard let httpResponse = response as? HTTPURLResponse else {
            return [:]
        }

        // swiftlint:disable avoid_all_header_fields
        let headers = httpResponse.allHeaderFields.reduce(into: [String: String]()) { result, entry in
            guard let key = entry.key as? String,
                  let value = entry.value as? String else {
                return
            }
            result[key] = value
        }
        // swiftlint:enable avoid_all_header_fields

        let sanitized = HTTPHeaderSanitizer.sanitizeResponseHeaders(
            headers,
            options: options.dataCollection
        )

        return sanitized.headers.reduce(into: [String: [String]]()) { result, entry in
            result[entry.key.lowercased(), default: []].append(entry.value)
        }
    }

    private func urlResponseStatusCode(_ response: URLResponse?) -> Int {
        (response as? HTTPURLResponse)?.statusCode ?? -1
    }

    func status(
        for task: URLSessionTask,
        state: URLSessionTask.State,
        error: Error? = nil
    ) -> SentrySpanStatus {
        switch state {
        case .canceling:
            return .cancelled
        case .completed:
            if error != nil || task.error != nil {
                return .unknownError
            }
            return spanStatus(forHTTPResponseStatusCode: urlResponseStatusCode(task.response))
        case .running:
            return .undefined
        // Suspended is not a terminal state: a task can be resumed or cancelled after being
        // suspended, so we don't map it to a span status.
        case .suspended:
            return .undefined
        @unknown default:
            return .undefined
        }
    }

    // https://develop.sentry.dev/sdk/event-payloads/span/
    private func spanStatus(forHTTPResponseStatusCode statusCode: Int) -> SentrySpanStatus {
        if (200..<300).contains(statusCode) {
            return .ok
        }

        switch statusCode {
        case 400:
            return .invalidArgument
        case 401:
            return .unauthenticated
        case 403:
            return .permissionDenied
        case 404:
            return .notFound
        case 409:
            return .aborted
        case 429:
            return .resourceExhausted
        case 500:
            return .internalError
        case 501:
            return .unimplemented
        case 503:
            return .unavailable
        case 504:
            return .deadlineExceeded
        default:
            return .undefined
        }
    }

    private func breadcrumbLevel(
        for sessionTask: URLSessionTask,
        responseStatusCode: Int
    ) -> SentryLevel {
        if sessionTask.error != nil || (500..<600).contains(responseStatusCode) {
            return .error
        }
        if (400..<500).contains(responseStatusCode) {
            return .warning
        }
        return .info
    }

    // MARK: - Session Replay network details

    #if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
    private func isNetworkDetailCaptureEnabled(
        for urlString: String,
        task: URLSessionTask
    ) -> Bool {
        guard networkDetailConfiguration.hasAllowUrls else {
            return false
        }

        let cacheKey = "\(networkDetailConfiguration.configurationID)||\(urlString)"

        if let cached = task.withNetworkTrackerState({
            $0.networkDetailCaptureDecisions[cacheKey]
        }) {
            return cached
        }

        // Perform pattern matching outside the task-state lock.
        let result = networkDetailConfiguration.isCaptureEnabled(for: urlString)

        return task.withNetworkTrackerState { state in
            if let cached = state.networkDetailCaptureDecisions[cacheKey] {
                return cached
            }
            state.networkDetailCaptureDecisions[cacheKey] = result
            return result
        }
    }

    private func captureRequestDetails(
        for sessionTask: URLSessionTask,
        networkCaptureBodies: Bool,
        networkRequestHeaders: [String]
    ) {
        // Completion may be the first capture for new-loader tasks, after currentRequest has
        // changed on a redirect. Keep the method, headers, and body from the same initial request.
        guard let request = SentryURLRequestWrapper(originalRequestOf: sessionTask)
                ?? SentryURLRequestWrapper(currentRequestOf: sessionTask) else {
            return
        }

        let details = sessionTask.withNetworkTrackerState { state -> SentryReplayNetworkDetails? in
            // Capture the initial request only.
            guard state.networkDetails == nil else {
                return nil
            }

            let newDetails = SentryReplayNetworkDetails(method: request.httpMethod ?? "GET")
            state.networkDetails = newDetails
            return newDetails
        }
        guard let details else {
            return
        }

        let rawBody = request.httpBody
        let requestSize = rawBody.map { NSNumber(value: $0.count) }

        // Safe: passing the whole dictionary, not a case-sensitive single-header lookup.
        // swiftlint:disable avoid_all_header_fields
        let allHeaders = request.allHTTPHeaderFields
        // swiftlint:enable avoid_all_header_fields
        details.setRequest(
            size: requestSize,
            bodyData: networkCaptureBodies ? rawBody : nil,
            contentType: request.value(forHTTPHeaderField: "content-type"),
            allHeaders: allHeaders,
            configuredHeaders: networkRequestHeaders
        )
    }
    #endif

    // MARK: - Helpers

    private func isTaskSupported(_ task: URLSessionTask) -> Bool {
        // Streams are usually long-lived connections, so we don't measure this transfer type.
        task is URLSessionDataTask || task is URLSessionDownloadTask || task is URLSessionUploadTask
    }

    private func isSentryRequestOnResume(_ url: URL, options: Options) -> Bool {
        guard let apiURL = options.parsedDsn?.url,
              let apiHost = apiURL.host,
              !apiURL.path.isEmpty else {
            return false
        }

        return url.host == apiHost && url.path.contains(apiURL.path)
    }

    private func isNewLoaderTask(_ task: URLSessionTask) -> Bool {
        // Both loaders expose tasks through the public URLSessionTask API, but their private
        // Objective-C runtime implementations have different class hierarchies.
        // Classic loader task classes inherit from URLSessionTask and expose the private setState:
        // transition that we swizzle to observe completion.
        //
        // The Network.framework loader does not inherit from URLSessionTask or use its state
        // transition. It can copy swizzled methods from URLSessionTask during initialization, so
        // the presence of setState: alone cannot identify the loader. We observe new-loader
        // completion by wrapping the public factory completion handler instead.
        // Detecting that hierarchy here prevents us from starting spans for new-loader tasks whose
        // completion we cannot observe, which would leave those spans unfinished.
        var currentClass: AnyClass? = type(of: task)
        while let candidate = currentClass {
            if candidate === URLSessionTask.self {
                return false
            }
            currentClass = class_getSuperclass(candidate)
        }
        return true
    }

    private func isDuplicateTask(_ request: SentryURLRequestWrapper, currentSpan: Span?) -> Bool {
        guard let traceHeader = request.value(forHTTPHeaderField: TraceHeader.httpHeaderField),
              let tracer = currentSpan.flatMap(SentryTracer.getTracer) else {
            return false
        }

        // watchOS can resume an internal task copy after the original task has been cancelled.
        // Its forwarded trace header still identifies the same request even when that span is
        // already finished. Restrict matching to our automatic HTTP spans, not caller-owned spans.
        return tracer.children.contains { child in
            child.origin == SentryTraceOriginAutoHttpNSURLSession
                && child.toTraceHeader().value() == traceHeader
        }
    }

    private func isSentryRequestOnStateChange(_ url: URL, options: Options) -> Bool {
        guard let apiURL = options.parsedDsn?.url,
              let urlHost = url.host,
              let apiHost = apiURL.host else {
            return false
        }

        return urlHost == apiHost && url.path.contains(apiURL.path)
    }

    private func addTraceWithoutTransaction(to task: URLSessionTask) {
        guard let options = hub.currentOptions else {
            return
        }

        let trace = SentryOutgoingTrace.current(scope: hub.scope, options: options)
        SentryTracePropagation.addBaggageHeader(
            trace.baggage,
            traceHeader: trace.traceHeader,
            propagateTraceparent: options.enablePropagateTraceparent,
            tracePropagationTargets: options.tracePropagationTargets,
            toRequest: task
        )
    }
}
// swiftlint:enable type_body_length file_length
