// swiftlint:disable file_length
internal import _SentryPrivate
import Foundation

// MARK: - Sending

extension SentryClientInternal {

    @discardableResult
    func sendEvent(
        _ event: Event,
        scope: Scope,
        alwaysAttachStacktrace: Bool,
        isFatalEvent: Bool = false,
        additionalEnvelopeItems: [SentryEnvelopeItem] = [],
        hint: Hint
    ) -> SentryId {
        let isFromPreviousProcess = isFatalEvent || event.isFromPreviousProcess
        populateHintAttachments(hint, scope: scope, isFromPreviousProcess: isFromPreviousProcess)
        hint.attachments = processAttachments(forEvent: event, attachments: hint.attachments)
        guard let preparedEvent = prepareEvent(
            event,
            scope: scope,
            alwaysAttachStacktrace: alwaysAttachStacktrace,
            isFatalEvent: isFatalEvent,
            hint: hint
        ) else {
            return SentryId.empty
        }

        let traceContext = getTraceState(
            event: event,
            scope: scope,
            currentScope: isFromPreviousProcess ? nil : currentScopeStorage.scope()
        )

        transportAdapter.send(
            event: preparedEvent,
            traceContext: traceContext,
            attachments: hint.attachments,
            additionalEnvelopeItems: additionalEnvelopeItems
        )

        return preparedEvent.eventId
    }

    @discardableResult
    func sendEvent(_ event: Event, session: SentrySession?, scope: Scope) -> SentryId {
        let hint = Hint()
        populateHintAttachments(hint, scope: scope, isFromPreviousProcess: event.isFatalEvent || event.isFromPreviousProcess)
        hint.attachments = processAttachments(forEvent: event, attachments: hint.attachments)
        return sendEvent(event, session: session, scope: scope, hint: hint)
    }

    @discardableResult
    func sendEvent(_ event: Event?, session: SentrySession?, scope: Scope, hint: Hint) -> SentryId {
        guard let event else {
            return SentryId.empty
        }

        let attachments = hint.attachments

        if event.isFatalEvent, let replay = event.context?["replay"] as? [String: Any] {
            scope.replayId = replay["replay_id"] as? String
        }

        let traceContext = getTraceState(
            event: event,
            scope: scope,
            currentScope: (event.isFatalEvent || event.isFromPreviousProcess) ? nil : currentScopeStorage.scope()
        )

        guard let session else {
            transportAdapter.send(event: event, traceContext: traceContext, attachments: attachments)
            return event.eventId
        }

        guard let releaseName = session.releaseName, !releaseName.isEmpty else {
            SentrySDKLog.debug(Self.dropSessionLogMessage)

            transportAdapter.send(event: event, traceContext: traceContext, attachments: attachments)
            return event.eventId
        }

        transportAdapter.send(event, with: session, traceContext: traceContext, attachments: attachments)

        return event.eventId
    }

    func getTraceState(event: Event, scope: Scope, currentScope: Scope?) -> TraceContext? {
        let currentScopeSpan = currentScope?.span
        let span: Any?
        if let transaction = event as? Transaction {
            span = transaction.trace
        } else {
            // Even envelopes without transactions can contain the trace state, allowing Sentry to
            // eventually sample attachments belonging to a transaction.
            span = currentScopeSpan ?? scope.span
        }

        if let tracer = SentryTracer.getTracer(span) {
            return TraceContext(tracer: tracer, scope: scope, options: options)
        }

        if event.error != nil || !(event.exceptions?.isEmpty ?? true) {
            let traceId = currentScopeSpan?.traceId ?? scope.propagationContext.traceId
            return TraceContext(trace: traceId, options: options, replayId: scope.replayId)
        }

        return nil
    }
}

// MARK: - Preparation

extension SentryClientInternal {

    func prepareEvent(_ event: Event?, scope: Scope, alwaysAttachStacktrace: Bool, isFatalEvent: Bool = false) -> Event? {
        prepareEvent(event, scope: scope, alwaysAttachStacktrace: alwaysAttachStacktrace, isFatalEvent: isFatalEvent, hint: Hint())
    }

    func prepareEvent(_ event: Event?, scope: Scope, alwaysAttachStacktrace: Bool, isFatalEvent: Bool, hint: Hint) -> Event? {
        prepareEvent(
            event,
            scope: scope,
            alwaysAttachStacktrace: alwaysAttachStacktrace,
            isFatalEvent: isFatalEvent,
            currentScope: currentScopeStorage.scope(),
            hint: hint
        )
    }

    // swiftlint:disable:next function_body_length cyclomatic_complexity
    func prepareEvent(
        _ event: Event?,
        scope: Scope,
        alwaysAttachStacktrace: Bool,
        isFatalEvent: Bool,
        currentScope: Scope?,
        hint: Hint
    ) -> Event? {
        guard var event else {
            return nil
        }

        guard !isDisabled else {
            logDisabledMessage()
            return nil
        }

        let eventIsNotATransaction = event.type != SentryEnvelopeItemTypes.transaction
        let eventIsNotReplay = event.type != SentryEnvelopeItemTypes.replayVideo
        let eventIsNotUserFeedback = event.type != SentryEnvelopeItemTypes.feedback

        // Transactions and replays have their own sampleRate
        if eventIsNotATransaction && eventIsNotReplay && eventIsNotUserFeedback && isSampled(options.sampleRate) {
            SentrySDKLog.debug("Event got sampled, will not send the event")
            recordLostEvent(.error, reason: .sampleRate)
            return nil
        }

        if event.dist == nil, let infoDict = Bundle.main.infoDictionary {
            event.dist = infoDict["CFBundleVersion"] as? String
        }

        // Use the values from SentryOptions as a fallback,
        // in case not yet set directly in the event nor in the scope:
        if event.releaseName == nil, let releaseName = options.releaseName {
            // If no release was already set (i.e: crashed on an older version) use
            // current release name
            event.releaseName = releaseName
        }

        if let dist = options.dist {
            event.dist = dist
        }

        SentryClientEventEnricher.setSdk(on: event, options: options)

        // Fatal events and events flagged as coming from a previous process, such as MetricKit
        // diagnostics delivered on a later launch, describe a process that no longer exists. The
        // current scope, the running app's state and mutable device data don't apply to them.
        let isFromPreviousProcess = isFatalEvent || event.isFromPreviousProcess

        // We don't want to attach debug meta and stacktraces for transactions, replays or user
        // feedback.
        if eventIsNotATransaction && eventIsNotReplay && eventIsNotUserFeedback {
            attachThreadsAndDebugMeta(to: event, alwaysAttachStacktrace: alwaysAttachStacktrace, isFromPreviousProcess: isFromPreviousProcess)
        }

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        if !isFromPreviousProcess && eventIsNotReplay {
            event.context = eventContextEnricher.enrichWithAppState(event.context ?? [:])
        }
#endif

        // Applying the current scope to an event from a previous process would attach data of the
        // current process.
        if !isFromPreviousProcess {
            event = scope.applyTo(event: event, maxBreadcrumbs: options.maxBreadcrumbs) ?? event
            currentScope?.overlay(on: event, maxBreadcrumb: options.maxBreadcrumbs)
        }

        if !eventIsNotReplay {
            event.breadcrumbs = nil
        }

        if SentryClientEventEnricher.isWatchdogTermination(event, isFatalEvent: isFatalEvent) {
            // Remove some mutable properties from the device/app contexts which are no longer
            // applicable
            SentryClientEventEnricher.removeExtraDeviceContext(from: event)
        } else if !isFromPreviousProcess {
            // Store the current free memory battery level and more mutable properties,
            // at the time of this event, but not for events from a previous process as the current
            // data isn't guaranteed to be the same as when they happened.
            SentryClientEventEnricher.applyExtraDeviceContext(to: event)
            SentryClientEventEnricher.applyCultureContext(to: event, locale: locale, timezone: timezone)
#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
            SentryClientEventEnricher.applyCurrentViewNames(to: event, scope: scope)
#endif
        }

        // With scope applied, before running callbacks run:
        if event.environment == nil {
            // We default to environment 'production' if nothing was set
            event.environment = options.environment
        }

        // Need to do this after the scope is applied cause this sets the user if there is any
        SentryClientEventEnricher.setUserIdIfNoUserSet(on: event, options: options)

        let processedEvent = runCallbacks(on: event, eventIsNotATransaction: eventIsNotATransaction, eventIsNotUserFeedback: eventIsNotUserFeedback, hint: hint)

        if let processedEvent, isFatalEvent, !SentrySDKInternal.lastRunStatusCalled {
            // We only want to call the callbacks once. It can occur that multiple crash events are
            // about to be sent.
            SentrySDKInternal.lastRunStatusCalled = true

            options.onLastRunStatusDetermined?(.didCrash, processedEvent)
        }

        return processedEvent
    }

    private func attachThreadsAndDebugMeta(to event: Event, alwaysAttachStacktrace: Bool, isFromPreviousProcess: Bool) {
        var shouldAttachStacktrace = alwaysAttachStacktrace || options.attachStacktrace || !(event.exceptions?.isEmpty ?? true)

#if os(iOS) || os(macOS) || os(visionOS)
        // MetricKit diagnostics describe past events. Current threads and images cannot fill in
        // missing diagnostic data, including when the call stack tree could not be decoded.
        shouldAttachStacktrace = shouldAttachStacktrace && !event.isMetricKitEvent()
#endif

        let threadsNotAttached = event.threads?.isEmpty ?? true

        if !isFromPreviousProcess && shouldAttachStacktrace && threadsNotAttached {
            let attachAll = event.attachAllThreadsOverride?.boolValue ?? options.attachAllThreads

            if attachAll {
                event.threads = threadInspector.getCurrentThreadsWithStackTrace()
            } else {
                event.threads = threadInspector.getCurrentThreads()
            }
        }

        let debugMetaNotAttached = event.debugMeta?.isEmpty ?? true
        if !isFromPreviousProcess && shouldAttachStacktrace && debugMetaNotAttached, let threads = event.threads {
            event.debugMeta = debugImageProvider.getDebugImagesFromCacheForThreads(threads: threads)
        }
    }

    /// Runs `beforeSendSpan`, `beforeSendTransaction` or `beforeSend`, and the event processors,
    /// and records client reports for what they drop.
    // swiftlint:disable:next cyclomatic_complexity
    private func runCallbacks(on event: Event, eventIsNotATransaction: Bool, eventIsNotUserFeedback: Bool, hint: Hint) -> Event? {
        let eventIsATransaction = !eventIsNotATransaction
        let transaction = eventIsATransaction ? event as? Transaction : nil

        var currentSpanCount = transaction?.spans.count ?? 0

        if let transaction, let beforeSendSpan = options.beforeSendSpan {
            transaction.spans = transaction.spans.compactMap { beforeSendSpan($0) }
            recordPartiallyDroppedSpans(transaction, reason: .beforeSend, currentSpanCount: &currentSpanCount)
        }

        var processedEvent: Event? = event
        if let transaction {
            if let beforeSendTransaction = options.beforeSendTransaction {
                processedEvent = beforeSendTransaction(transaction, hint)
            }
            if let processedTransaction = processedEvent as? Transaction {
                recordPartiallyDroppedSpans(processedTransaction, reason: .beforeSend, currentSpanCount: &currentSpanCount)
            } else if processedEvent == nil {
                recordLost(eventIsNotATransaction: false, reason: .beforeSend)
                // We dropped the whole transaction, the dropped count includes all child spans + 1
                // root span
                recordLostSpan(reason: .beforeSend, quantity: currentSpanCount + 1)
            }
        } else if eventIsNotUserFeedback && !eventIsATransaction {
            if let beforeSend = options.beforeSend {
                processedEvent = beforeSend(event, hint)
            }
            if processedEvent == nil {
                recordLost(eventIsNotATransaction: true, reason: .beforeSend)
            }
        }

        guard let eventToProcess = processedEvent else {
            // If the event is dropped by beforeSend we should not execute event processors as they
            // might trigger e.g. unnecessary replay capture
            return nil
        }

        processedEvent = callEventProcessors(eventToProcess)
        if let processedTransaction = processedEvent as? Transaction {
            recordPartiallyDroppedSpans(processedTransaction, reason: .eventProcessor, currentSpanCount: &currentSpanCount)
        } else if processedEvent == nil {
            recordLost(eventIsNotATransaction: eventIsNotATransaction, reason: .eventProcessor)
            if eventIsATransaction {
                // We dropped the whole transaction, the dropped count includes all child spans + 1
                // root span
                recordLostSpan(reason: .eventProcessor, quantity: currentSpanCount + 1)
            }
        }

        return processedEvent
    }

    private func recordPartiallyDroppedSpans(_ transaction: Transaction, reason: SentryDiscardReason, currentSpanCount: inout Int) {
        // If some spans got removed we still report them as dropped
        let spanCountAfter = transaction.spans.count
        let droppedSpanCount = currentSpanCount - spanCountAfter
        if droppedSpanCount > 0 {
            recordLostSpan(reason: reason, quantity: droppedSpanCount)
        }
        currentSpanCount = spanCountAfter
    }

    func isSampled(_ sampleRate: NSNumber?) -> Bool {
        guard let sampleRate else {
            return false
        }

        return random.nextNumber() > sampleRate.doubleValue
    }

    private func callEventProcessors(_ event: Event) -> Event? {
        let newEvent = SentryDependencyContainer.sharedInstance().globalEventProcessor.reportAll(event)
        if newEvent == nil {
            SentrySDKLog.debug("SentryScope callEventProcessors: An event processor decided to remove this event.")
        }
        return newEvent
    }

    private func recordLost(eventIsNotATransaction: Bool, reason: SentryDiscardReason) {
        recordLostEvent(eventIsNotATransaction ? .error : .transaction, reason: reason)
    }

    private func recordLostSpan(reason: SentryDiscardReason, quantity: Int) {
        recordLostEvent(.span, reason: reason, quantity: UInt(max(0, quantity)))
    }
}

// MARK: - Helpers

extension SentryClientInternal {

    /// Whether a captured event counts as an error of the current session, like errors captured
    /// through the event-capture API of the Java and Native SDKs.
    ///
    /// The sessions specification counts every event of level error or higher, which includes app
    /// hangs the app recovered from. Events from a previous process, such as MetricKit diagnostics
    /// or an app hang of a process that crashed, are captured through this path too, but they don't
    /// describe an error of the running session, so they don't count.
    static func shouldIncrementSessionErrors(_ event: Event) -> Bool {
        if event.isFromPreviousProcess {
            return false
        }

        if event.level.rawValue >= SentryLevel.error.rawValue {
            return true
        }

        // Events without a level default to error in Sentry.
        return event.level == .none && !(event.exceptions?.isEmpty ?? true)
    }

    static func isValidFeedbackEvent(_ event: Event) -> Bool {
        guard let feedback = event.context?["feedback"] as? [String: Any] else {
            return false
        }

        guard let message = feedback["message"] as? String, SentryFeedbackValidator.isValidMessage(message) else {
            return false
        }

        if let associatedEventId = feedback["associated_event_id"] {
            guard let associatedEventId = associatedEventId as? String, isUUIDString(associatedEventId) else {
                return false
            }
        }

        return true
    }

    /// Accepts both the dashed UUID format and the 32-character format Sentry uses for IDs.
    private static func isUUIDString(_ string: String) -> Bool {
        if UUID(uuidString: string) != nil {
            return true
        }

        let characters = Array(string.utf16)
        guard characters.count == 32 else {
            return false
        }

        var dashed = [unichar]()
        for (index, character) in characters.enumerated() {
            if index == 8 || index == 12 || index == 16 || index == 20 {
                dashed.append(unichar(UInt8(ascii: "-")))
            }
            dashed.append(character)
        }
        return UUID(uuidString: String(utf16CodeUnits: dashed, count: dashed.count)) != nil
    }
}
// swiftlint:enable file_length
