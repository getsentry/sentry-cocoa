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
            event.context = Contexts(eventContextEnricher.enrichWithAppState(event.context?.dictionary ?? [:]))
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
