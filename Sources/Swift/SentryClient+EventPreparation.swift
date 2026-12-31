internal import _SentryPrivate
import Foundation

// MARK: - Preparation

extension SentryClient {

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

    /// Steps 1 to 3 of the event pipeline, see `captureThroughPipeline`: the disabled check, the scope
    /// and event processors, and the `beforeSend` callbacks.
    ///
    /// Returns `nil` when the event is dropped.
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

        let isReplay = event.type == SentryEnvelopeItemTypes.replayVideo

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
        if Self.isErrorEvent(event) {
            attachThreadsAndDebugMeta(to: event, alwaysAttachStacktrace: alwaysAttachStacktrace, isFromPreviousProcess: isFromPreviousProcess)
        }

#if (os(iOS) || os(tvOS) || os(visionOS)) && !SENTRY_NO_UI_FRAMEWORK
        if !isFromPreviousProcess && !isReplay {
            event.context = eventContextEnricher.enrichWithAppState(event.context ?? [:])
        }
#endif

        // Applying the current scope to an event from a previous process would attach data of the
        // current process.
        if !isFromPreviousProcess {
            event = scope.applyTo(event: event, maxBreadcrumbs: options.maxBreadcrumbs) ?? event
            currentScope?.overlay(on: event, maxBreadcrumb: options.maxBreadcrumbs)
        }

        if isReplay {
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

        return runCallbacks(on: event, hint: hint)
    }

    /// Transactions, replays and user feedback have their own sampling and callbacks, so
    /// `sampleRate` and `beforeSend` don't apply to them.
    static func isErrorEvent(_ event: Event) -> Bool {
        event.type != SentryEnvelopeItemTypes.transaction
            && event.type != SentryEnvelopeItemTypes.replayVideo
            && event.type != SentryEnvelopeItemTypes.feedback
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

    /// Runs the event processors, followed by the `beforeSend` callbacks for the type of the event,
    /// and records client reports for what they drop.
    private func runCallbacks(on event: Event, hint: Hint) -> Event? {
        if let transaction = event as? Transaction {
            return runTransactionCallbacks(on: transaction, hint: hint)
        }

        guard let processedEvent = callEventProcessors(event) else {
            recordLostEvent(.error, reason: .eventProcessor)
            return nil
        }

        guard Self.isErrorEvent(processedEvent), let beforeSend = options.beforeSend else {
            return processedEvent
        }

        guard let eventToSend = beforeSend(processedEvent, hint) else {
            recordLostEvent(.error, reason: .beforeSend)
            return nil
        }

        return eventToSend
    }

    private func runTransactionCallbacks(on transaction: Transaction, hint: Hint) -> Event? {
        var currentSpanCount = transaction.spans.count

        guard let processedEvent = callEventProcessors(transaction) else {
            recordLostTransaction(reason: .eventProcessor, spanCount: currentSpanCount)
            return nil
        }
        guard let processedTransaction = processedEvent as? Transaction else {
            return processedEvent
        }
        recordPartiallyDroppedSpans(processedTransaction, reason: .eventProcessor, currentSpanCount: &currentSpanCount)

        if let beforeSendSpan = options.beforeSendSpan {
            processedTransaction.spans = processedTransaction.spans.compactMap { beforeSendSpan($0) }
            recordPartiallyDroppedSpans(processedTransaction, reason: .beforeSend, currentSpanCount: &currentSpanCount)
        }

        guard let beforeSendTransaction = options.beforeSendTransaction else {
            return processedTransaction
        }

        guard let transactionToSend = beforeSendTransaction(processedTransaction, hint) else {
            recordLostTransaction(reason: .beforeSend, spanCount: currentSpanCount)
            return nil
        }
        recordPartiallyDroppedSpans(transactionToSend, reason: .beforeSend, currentSpanCount: &currentSpanCount)

        return transactionToSend
    }

    private func recordLostTransaction(reason: SentryDiscardReason, spanCount: Int) {
        recordLostEvent(.transaction, reason: reason)
        // The dropped count includes all child spans + 1 root span
        recordLostSpan(reason: reason, quantity: spanCount + 1)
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

    private func recordLostSpan(reason: SentryDiscardReason, quantity: Int) {
        recordLostEvent(.span, reason: reason, quantity: UInt(max(0, quantity)))
    }
}
