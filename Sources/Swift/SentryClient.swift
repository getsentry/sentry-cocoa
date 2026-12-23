// swiftlint:disable missing_docs file_length type_body_length
internal import _SentryPrivate
import Foundation

@objc @_spi(Private) public protocol SentrySessionDelegate: NSObjectProtocol {
    func incrementSessionErrors() -> SentrySession?
}

/// The Sentry client is responsible for capturing events and sending them to Sentry. It prepares
/// events, applies the scope, runs the callbacks from the options and hands the result to the
/// transport.
///
/// Members marked `@_spi(Private)` are for the SDK itself and for hybrid SDKs. They aren't part of
/// the public API.
@objc public class SentryClient: NSObject {

    static let dropSessionLogMessage = "Session has no release name. Won't send it."

    /// Indicates whether the client is enabled and will send events to Sentry. Only `close`
    /// changes it. See `isDisabled` for the check that also covers the options.
    @objc public private(set) var isEnabled = true

    /// The options used to configure this client.
    @objc public var options: Options
    @_spi(Private) @objc public var fileManager: SentryFileManager
    @_spi(Private) @objc public var threadInspector: SentryDefaultThreadInspector

    /// The hub sets and clears the delegate when it binds a client, which can happen concurrently
    /// from several threads. A Swift `weak` reference isn't safe to write concurrently, so the lock
    /// guards every access.
    @_spi(Private) @objc public var sessionDelegate: SentrySessionDelegate? {
        get { sessionDelegateStorage.withLock { $0.delegate } }
        set { sessionDelegateStorage.withLock { $0.delegate = newValue } }
    }
    private let sessionDelegateStorage = SentryMutex(WeakSessionDelegate())

    @objc var transportAdapter: SentryTransportAdapter
    @objc var telemetryProcessor: SentryObjCTelemetryProcessor
    var logScopeApplier: SentryLogScopeApplier
    let debugImageProvider: SentryDebugImageProvider
    let random: SentryRandomProtocol
    let locale: Locale
    let timezone: TimeZone
    let eventContextEnricher: SentryEventContextEnricher
    let dispatchQueueWrapper: SentryDispatchQueueWrapper
    let currentScopeStorage: SentryCurrentScopeStorage
    let attachments: SentryClientAttachments

    // MARK: - Initialization

    /// Initializes a `SentryClient` with the dependencies of the SDK.
    /// - Parameter options: The options to configure the client with.
    /// - Returns: An initialized `SentryClient` or `nil` if the file system can't be set up.
    @objc public convenience init?(options: Options) {
        let dependencies = SentryDependencyContainer.sharedInstance()

        let fileManager: SentryFileManager
        do {
            fileManager = try SentryFileManager(
                options: options,
                dateProvider: dependencies.dateProvider,
                dispatchQueueWrapper: dependencies.dispatchQueueWrapper
            )
        } catch {
            SentrySDKLog.fatal("Failed to initialize file system: \(error.localizedDescription)")
            return nil
        }

        let transports = TransportInitializer.initTransports(
            options,
            dateProvider: dependencies.dateProvider,
            sentryFileManager: fileManager,
            rateLimits: dependencies.rateLimits,
            reachability: dependencies.reachability
        ) as? [Transport] ?? []

        self.init(
            options: options,
            dateProvider: dependencies.dateProvider,
            transportAdapter: SentryTransportAdapter(transports: transports, options: options),
            fileManager: fileManager,
            threadInspector: SentryDefaultThreadInspector(options: options),
            debugImageProvider: dependencies.debugImageProvider,
            random: dependencies.random,
            locale: Locale.autoupdatingCurrent,
            timezone: Calendar.autoupdatingCurrent.timeZone,
            eventContextEnricher: dependencies.eventContextEnricher,
            binaryImageCache: dependencies.binaryImageCache,
            dispatchQueueWrapper: dependencies.dispatchQueueWrapper,
            currentScopeStorage: dependencies.currentScopeStorage
        )
    }

    @_spi(Private) @objc public init(
        options: Options,
        dateProvider: SentryCurrentDateProvider,
        transportAdapter: SentryTransportAdapter,
        fileManager: SentryFileManager,
        threadInspector: SentryDefaultThreadInspector,
        debugImageProvider: SentryDebugImageProvider,
        random: SentryRandomProtocol,
        locale: Locale,
        timezone: TimeZone,
        eventContextEnricher: SentryEventContextEnricher,
        binaryImageCache: SentryBinaryImageCache,
        dispatchQueueWrapper: SentryDispatchQueueWrapper,
        currentScopeStorage: SentryCurrentScopeStorage = SentryDependencyContainer.sharedInstance().currentScopeStorage
    ) {
        self.options = options
        self.transportAdapter = transportAdapter
        self.fileManager = fileManager
        self.threadInspector = threadInspector
        self.random = random
        self.debugImageProvider = debugImageProvider
        self.locale = locale
        self.timezone = timezone
        self.eventContextEnricher = eventContextEnricher
        self.dispatchQueueWrapper = dispatchQueueWrapper
        self.currentScopeStorage = currentScopeStorage
        self.attachments = SentryClientAttachments(currentScopeStorage: currentScopeStorage)
        self.telemetryProcessor = SentryTelemetryProcessorFactory.getProcessor(
            transport: SentryDefaultTelemetryProcessorTransport(transportAdapter: transportAdapter),
            dependencies: SentryDependencyContainer.sharedInstance()
        )
        self.logScopeApplier = SentryDefaultLogScopeApplier(
            environment: options.environment,
            releaseName: options.releaseName,
            cacheDirectoryPath: options.cacheDirectoryPath,
            shouldAddDefaultUserId: options.dataCollection.userInfo
        )
        super.init()

        binaryImageCache.start(options.debug)

        // The SDK stores the installationID in a file. The first call requires file IO. To avoid
        // executing this on the main thread, we cache the installationID async here.
        SentryInstallation.cacheIDAsync(withCacheDirectoryPath: options.cacheDirectoryPath)

        fileManager.deleteOldEnvelopeItems()
    }

    // MARK: - State

    /// Broader than `isEnabled`: `isEnabled` only reflects `close`, while this also returns `true`
    /// for `options.enabled == false` or no DSN.
    @_spi(Private) @objc public var isDisabled: Bool {
        !isEnabled || !options.enabled || options.parsedDsn == nil
    }

    /// Logs that data is dropped because the client is disabled, so every capture path logs the
    /// same message.
    @_spi(Private) @objc public func logDisabledMessage() {
        SentrySDKLog.debug("SDK disabled or no DSN set. Won't do anything.")
    }

    // MARK: - Capturing messages, exceptions, errors and events

    /// Captures a message event and sends it to Sentry.
    /// - Parameter message: The message to send to Sentry.
    /// - Returns: The `SentryId` of the event or `SentryId.empty` if the event is not sent.
    @objc(captureMessage:)
    @discardableResult public func capture(message: String) -> SentryId {
        capture(message: message, scope: Scope())
    }

    /// Captures a message event and sends it to Sentry.
    /// - Parameters:
    ///   - message: The message to send to Sentry.
    ///   - scope: The scope containing event metadata.
    /// - Returns: The `SentryId` of the event or `SentryId.empty` if the event is not sent.
    @objc(captureMessage:withScope:)
    @discardableResult public func capture(message: String, scope: Scope) -> SentryId {
        capture(message: message, scope: scope, hint: nil)
    }

    @_spi(Private) @objc(captureMessage:withScope:attachAllThreads:)
    @discardableResult public func capture(message: String, scope: Scope, attachAllThreads: NSNumber?) -> SentryId {
        let event = Event(level: .info)
        event.message = SentryMessage(formatted: message)
        event.attachAllThreadsOverride = attachAllThreads
        return sendEvent(event, scope: scope, alwaysAttachStacktrace: false, hint: Hint())
    }

    @_spi(Private) @objc(captureMessage:withScope:hint:)
    @discardableResult public func capture(message: String, scope: Scope, hint: Hint?) -> SentryId {
        let event = Event(level: .info)
        event.message = SentryMessage(formatted: message)
        return sendEvent(event, scope: scope, alwaysAttachStacktrace: false, hint: hint ?? Hint())
    }

    /// Captures an exception event and sends it to Sentry.
    /// - Parameter exception: The exception to send to Sentry.
    /// - Returns: The `SentryId` of the event or `SentryId.empty` if the event is not sent.
    @objc(captureException:)
    @discardableResult public func capture(exception: NSException) -> SentryId {
        capture(exception: exception, scope: Scope())
    }

    /// Captures an exception event and sends it to Sentry.
    /// - Parameters:
    ///   - exception: The exception to send to Sentry.
    ///   - scope: The scope containing event metadata.
    /// - Returns: The `SentryId` of the event or `SentryId.empty` if the event is not sent.
    @objc(captureException:withScope:)
    @discardableResult public func capture(exception: NSException, scope: Scope) -> SentryId {
        capture(exception: exception, scope: scope, hint: nil)
    }

    @_spi(Private) @objc(captureException:withScope:attachAllThreads:)
    @discardableResult public func capture(exception: NSException, scope: Scope, attachAllThreads: NSNumber?) -> SentryId {
        let event = SentryErrorEventBuilder.buildExceptionEvent(exception)
        event.attachAllThreadsOverride = attachAllThreads
        return captureEventIncrementingSessionErrorCount(event, with: scope, hint: Hint(exception: exception))
    }

    @_spi(Private) @objc(captureException:withScope:hint:)
    @discardableResult public func capture(exception: NSException, scope: Scope, hint: Hint?) -> SentryId {
        let resolvedHint = hint ?? Hint()
        let event = SentryErrorEventBuilder.buildExceptionEvent(exception)
        if resolvedHint.originalException == nil {
            resolvedHint.originalException = exception
        }
        return captureEventIncrementingSessionErrorCount(event, with: scope, hint: resolvedHint)
    }

    /// Captures an error event and sends it to Sentry.
    /// - Parameter error: The error to send to Sentry.
    /// - Returns: The `SentryId` of the event or `SentryId.empty` if the event is not sent.
    @objc(captureError:)
    @discardableResult public func capture(error: Error) -> SentryId {
        capture(error: error, scope: Scope())
    }

    /// Captures an error event and sends it to Sentry.
    /// - Parameters:
    ///   - error: The error to send to Sentry.
    ///   - scope: The scope containing event metadata.
    /// - Returns: The `SentryId` of the event or `SentryId.empty` if the event is not sent.
    @objc(captureError:withScope:)
    @discardableResult public func capture(error: Error, scope: Scope) -> SentryId {
        capture(error: error, scope: scope, hint: nil)
    }

    @_spi(Private) @objc(captureError:withScope:attachAllThreads:)
    @discardableResult public func capture(error: Error, scope: Scope, attachAllThreads: NSNumber?) -> SentryId {
        let event = SentryErrorEventBuilder.buildErrorEvent(error as NSError)
        event.attachAllThreadsOverride = attachAllThreads
        return captureEventIncrementingSessionErrorCount(event, with: scope, hint: Hint(error: error))
    }

    @_spi(Private) @objc(captureError:withScope:hint:)
    @discardableResult public func capture(error: Error, scope: Scope, hint: Hint?) -> SentryId {
        let resolvedHint = hint ?? Hint()
        let event = SentryErrorEventBuilder.buildErrorEvent(error as NSError)
        if resolvedHint.originalError == nil {
            resolvedHint.originalError = error
        }
        return captureEventIncrementingSessionErrorCount(event, with: scope, hint: resolvedHint)
    }

    // MARK: - Capturing events

    /// Captures a manually created event and sends it to Sentry.
    /// - Parameter event: The event to send to Sentry.
    /// - Returns: The `SentryId` of the event or `SentryId.empty` if the event is not sent.
    @objc(captureEvent:)
    @discardableResult public func capture(event: Event) -> SentryId {
        capture(event: event, scope: Scope())
    }

    /// Captures a manually created event and sends it to Sentry.
    /// - Parameters:
    ///   - event: The event to send to Sentry.
    ///   - scope: The scope containing event metadata.
    /// - Returns: The `SentryId` of the event or `SentryId.empty` if the event is not sent.
    @objc(captureEvent:withScope:)
    @discardableResult public func capture(event: Event, scope: Scope) -> SentryId {
        capture(event: event, scope: scope, hint: nil)
    }

    @_spi(Private) @objc(captureEvent:withScope:additionalEnvelopeItems:)
    @discardableResult public func capture(event: Event, scope: Scope, additionalEnvelopeItems: [SentryEnvelopeItem]) -> SentryId {
        let hint = Hint()
        // Only transactions pass additional envelope items, and the session path can't send them.
        if additionalEnvelopeItems.isEmpty && Self.shouldIncrementSessionErrors(event) {
            return captureEventIncrementingSessionErrorCount(event, with: scope, alwaysAttachStacktrace: false, hint: hint)
        }

        return sendEvent(event, scope: scope, alwaysAttachStacktrace: false, additionalEnvelopeItems: additionalEnvelopeItems, hint: hint)
    }

    @_spi(Private) @objc(captureEvent:withScope:hint:)
    @discardableResult public func capture(event: Event, scope: Scope, hint: Hint?) -> SentryId {
        let resolvedHint = hint ?? Hint()
        if Self.shouldIncrementSessionErrors(event) {
            return captureEventIncrementingSessionErrorCount(event, with: scope, alwaysAttachStacktrace: false, hint: resolvedHint)
        }

        return sendEvent(event, scope: scope, alwaysAttachStacktrace: false, hint: resolvedHint)
    }

    // MARK: - Sessions and crashes

    @_spi(Private) @objc(captureFatalEvent:withScope:)
    @discardableResult public func captureFatalEvent(_ event: Event, with scope: Scope) -> SentryId {
        sendEvent(event, scope: scope, alwaysAttachStacktrace: false, isFatalEvent: true, hint: Hint())
    }

    @_spi(Private) @objc(captureFatalEvent:withSession:withScope:)
    @discardableResult public func captureFatalEvent(_ event: Event, with session: SentrySession, with scope: Scope) -> SentryId {
        let hint = Hint()
        populateHintAttachments(hint, scope: scope, isFromPreviousProcess: true)
        hint.attachments = processAttachments(forEvent: event, attachments: hint.attachments)
        let preparedEvent = prepareEvent(event, scope: scope, alwaysAttachStacktrace: false, isFatalEvent: true, hint: hint)
        return sendEvent(preparedEvent, session: session, scope: scope, hint: hint)
    }

    @_spi(Private) @objc(saveCrashTransaction:withScope:)
    public func saveCrashTransaction(transaction: Transaction, scope: Scope) {
        // Populate the hint so beforeSendTransaction sees the same attachments as for regular
        // transactions. Attachments are only informational here because storeEvent doesn't send them.
        let hint = Hint()
        populateHintAttachments(hint, scope: scope, isFromPreviousProcess: false)
        guard let preparedEvent = prepareEvent(transaction, scope: scope, alwaysAttachStacktrace: false, isFatalEvent: false, hint: hint) else {
            return
        }

        let traceContext = getTraceState(event: transaction, scope: scope, currentScope: nil)
        transportAdapter.store(preparedEvent, traceContext: traceContext)
    }

    @_spi(Private) @objc(captureEventIncrementingSessionErrorCount:withScope:)
    @discardableResult public func captureEventIncrementingSessionErrorCount(_ event: Event, with scope: Scope) -> SentryId {
        captureEventIncrementingSessionErrorCount(event, with: scope, hint: Hint())
    }

    @_spi(Private) @objc(captureEventIncrementingSessionErrorCount:withScope:hint:)
    @discardableResult public func captureEventIncrementingSessionErrorCount(_ event: Event, with scope: Scope, hint: Hint) -> SentryId {
        captureEventIncrementingSessionErrorCount(event, with: scope, alwaysAttachStacktrace: true, hint: hint)
    }

    @_spi(Private) @objc(captureSession:)
    public func capture(session: SentrySession) {
        guard let releaseName = session.releaseName, !releaseName.isEmpty else {
            SentrySDKLog.debug(Self.dropSessionLogMessage)
            return
        }

        let item = SentryEnvelopeItem(session: session)
        capture(envelope: SentryEnvelope(header: SentryEnvelopeHeader.empty(), singleItem: item))
    }

    // MARK: - Envelopes and client reports

    @_spi(Private) @objc(captureEnvelope:)
    public func capture(envelope: SentryEnvelope) {
        guard !isDisabled else {
            logDisabledMessage()
            return
        }

        transportAdapter.send(envelope: envelope)
    }

    /// Needed by hybrid SDKs as react-native to synchronously store an envelope to disk.
    @_spi(Private) @objc(storeEnvelope:)
    public func store(_ envelope: SentryEnvelope) {
        fileManager.store(envelope)
    }

    @_spi(Private) @objc(recordLostEvent:reason:)
    public func recordLostEvent(_ category: SentryDataCategory, reason: SentryDiscardReason) {
        transportAdapter.recordLostEvent(category, reason: reason)
    }

    @_spi(Private) @objc(recordLostEvent:reason:quantity:)
    public func recordLostEvent(_ category: SentryDataCategory, reason: SentryDiscardReason, quantity: UInt) {
        transportAdapter.recordLostEvent(category, reason: reason, quantity: quantity)
    }

    // MARK: - Attachments

    var attachmentProcessors: [SentryClientAttachmentProcessor] {
        attachments.processors
    }

    func addAttachmentProcessor(_ attachmentProcessor: SentryClientAttachmentProcessor) {
        attachments.addProcessor(attachmentProcessor)
    }

    func removeAttachmentProcessor(_ attachmentProcessor: SentryClientAttachmentProcessor) {
        attachments.removeProcessor(attachmentProcessor)
    }

    func populateHintAttachments(_ hint: Hint, scope: Scope, isFromPreviousProcess: Bool) {
        attachments.populateHintAttachments(hint, scope: scope, isFromPreviousProcess: isFromPreviousProcess)
    }

    func processAttachments(forEvent event: Event, attachments: [Attachment]) -> [Attachment] {
        self.attachments.processAttachments(attachments, for: event)
    }

    // MARK: - Replay and feedback

    @_spi(Private) @objc(captureReplayEvent:replayRecording:video:withScope:)
    public func capture(_ replayEvent: SentryReplayEvent, replayRecording: SentryReplayRecording, video videoURL: URL, with scope: Scope) {
        guard let preparedEvent = prepareEvent(replayEvent, scope: scope, alwaysAttachStacktrace: false) else {
            SentrySDKLog.debug("The replay event was filtered out in prepare event. The replay was discarded.")
            return
        }

        // Only check the type of the returned event, as the instance could be changed in the event
        // preprocessor and before-send handlers.
        guard let replayEvent = preparedEvent as? SentryReplayEvent else {
            SentrySDKLog.error("The event preprocessor didn't update the replay event in place. The replay was discarded.")
            return
        }

        guard let videoEnvelopeItem = SentryEnvelopeItem(replayEvent: replayEvent, replayRecording: replayRecording, video: videoURL) else {
            SentrySDKLog.error("The Session Replay segment will not be sent to Sentry because an Envelope Item could not be created.")
            // Record a counted lost event in case preparing the event (e.g. encoding the event) failed.
            // This is used to determine if replay events are missing due to an error in the SDK.
            recordLostEvent(.replay, reason: .insufficientData, quantity: 1)
            return
        }

        // Hybrid SDKs may override the sdk info for a replay Event,
        // the same SDK should be used for the envelope header.
        let envelopeHeader = SentryEnvelopeHeader(id: replayEvent.eventId, sdkInfo: replayEvent.sdk)
        capture(envelope: SentryEnvelope(header: envelopeHeader, items: [videoEnvelopeItem]))
    }

    /// Captures a new-style user feedback and sends it to Sentry.
    @objc(captureFeedback:withScope:)
    public func capture(feedback: SentryFeedback, scope: Scope) {
        captureSerializedFeedback(
            feedback.serialize(),
            withEventId: feedback.eventId.sentryIdString,
            attachments: feedback.attachmentsForEnvelope(),
            scope: scope,
            currentScope: currentScopeStorage.scope()
        )
    }

    @_spi(Private) @objc(captureSerializedFeedback:withEventId:attachments:scope:)
    public func captureSerializedFeedback(_ serializedFeedback: [String: Any], withEventId feedbackEventId: String, attachments feedbackAttachments: [Attachment], scope: Scope) {
        captureSerializedFeedback(
            serializedFeedback,
            withEventId: feedbackEventId,
            attachments: feedbackAttachments,
            scope: scope,
            currentScope: currentScopeStorage.scope()
        )
    }

    // MARK: - Telemetry

    /// Captures a log entry and sends it to Sentry.
    /// - Parameters:
    ///   - log: The log entry to send to Sentry.
    ///   - scope: The scope containing event metadata.
    @objc(captureLog:withScope:)
    public func capture(log: SentryLog, scope: Scope) {
        _swiftCaptureLog(log, with: scope)
    }

    @_spi(Private) @objc(_swiftCaptureLog:withScope:)
    public func _swiftCaptureLog(_ log: NSObject, with scope: Scope) {
        guard !isDisabled else {
            logDisabledMessage()
            return
        }

        guard let log = log as? SentryLog else {
            return
        }

        // Custom attribute precedence: caller > current scope > global scope. Trace correlation,
        // user, and the other reserved attributes come from the global scope only.
        let enrichedLog = logScopeApplier.applyScope(scope, currentScope: currentScopeStorage.scope(), toLog: log)
        var logToSend = enrichedLog

        if let beforeSendLog = options.beforeSendLog {
            guard let processedLog = beforeSendLog(enrichedLog) else {
                SentrySDKLog.debug("Log dropped by beforeSendLog callback.")
                recordDroppedItemInClientReport(itemCategory: .logItem, byteCategory: .logByte) {
                    SentryLogClientReport.serializedByteCount(for: enrichedLog)
                }
                return
            }
            logToSend = processedLog
        }

        telemetryProcessor.add(log: logToSend)
    }

    /// Exposes the telemetry processor so Swift code can forward metrics to it directly.
    /// `SentryMetric` is a Swift struct and cannot be passed through Objective-C methods.
    @_spi(Private) @objc public func getTelemetryProcessor() -> SentryObjCTelemetryProcessor {
        telemetryProcessor
    }

    /// Records a dropped trace metric. Boxed in `SentryMetricObjC` because `SentryMetric` is a
    /// Swift struct.
    @_spi(Private) @objc(recordDroppedTraceMetricInClientReport:)
    public func recordDroppedTraceMetric(inClientReport metric: SentryMetricObjC) {
        recordDroppedItemInClientReport(itemCategory: .traceMetric, byteCategory: .traceMetricByte) {
            metric.serializedByteCount()
        }
    }

    private func recordDroppedItemInClientReport(itemCategory: SentryDataCategory, byteCategory: SentryDataCategory, byteCount: @escaping () -> UInt) {
        // Offload to a background queue: serializing the item to determine its byte size is too
        // expensive to run inline in a beforeSend callback, which runs on the calling thread and
        // must stay fast.
        dispatchQueueWrapper.dispatchAsync { [weak self] in
            guard let self else {
                return
            }
            let byteCount = byteCount()
            self.recordLostEvent(itemCategory, reason: .beforeSend)
            self.recordLostEvent(byteCategory, reason: .beforeSend, quantity: byteCount)
        }
    }

    // MARK: - Flushing and closing

    /// Waits synchronously for the SDK to flush out all queued and cached items for up to the
    /// specified timeout in seconds. If there is no internet connection, the function returns
    /// immediately. The SDK doesn't dispose the client or the hub.
    @objc(flush:)
    public func flush(timeout: TimeInterval) {
        let forwardingTelemetryDataDuration = telemetryProcessor.forwardTelemetryData()
        // Calculate remaining timeout for transport flush.
        // We subtract the time already spent capturing logs to respect the overall timeout.
        // If log capture took longer than the timeout, we use 0.0 which will still trigger
        // sending events but won't block waiting for completion.
        transportAdapter.flush(max(0.0, timeout - forwardingTelemetryDataDuration))
    }

    /// Disables the client and calls flush with `Options.shutdownTimeInterval`.
    @objc public func close() {
        close(timeout: options.shutdownTimeInterval)
    }

    /// Disables the client and calls flush with the specified timeout.
    @_spi(Private) @objc(closeWithTimeout:)
    public func close(timeout: TimeInterval) {
        isEnabled = false
        flush(timeout: timeout)
        SentrySDKLog.debug("Closed the Client.")
    }
}

extension SentryHubInternal {
    /// The client bound to the hub. The Objective-C header types it as `id`, so that Swift can
    /// import the declaration regardless of the language the client is implemented in.
    func getClient() -> SentryClient? {
        getClientObject() as? SentryClient
    }
}

private struct WeakSessionDelegate {
    weak var delegate: SentrySessionDelegate?
}
// swiftlint:enable missing_docs file_length type_body_length
