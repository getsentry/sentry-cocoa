internal import _SentryPrivate
import Foundation

// MARK: - Sending

extension SentryClient {

    /// How capturing an event affects the session.
    enum SessionUpdate {
        /// The event doesn't affect any session.
        case none
        /// The event is an error of the current session.
        case incrementErrors
        /// The event is the crash that ended this session of a previous run.
        case crashed(SentrySession)
    }

    /// Captures an event in the order of the event pipeline of the Client specification:
    /// https://develop.sentry.dev/sdk/foundations/client/#event-pipeline
    ///
    /// Steps 2 and 3 drop events the developer chose to ignore, so those don't update the session.
    /// Sampling only saves quota, so it comes after the session update.
    @discardableResult
    func captureThroughPipeline(
        _ event: Event,
        scope: Scope,
        alwaysAttachStacktrace: Bool,
        isFatalEvent: Bool = false,
        sessionUpdate: SessionUpdate = .none,
        additionalEnvelopeItems: [SentryEnvelopeItem] = [],
        hint: Hint
    ) -> SentryId {
        let isFromPreviousProcess = isFatalEvent || event.isFromPreviousProcess
        populateHintAttachments(hint, scope: scope, isFromPreviousProcess: isFromPreviousProcess)
        hint.attachments = processAttachments(forEvent: event, attachments: hint.attachments)

        // Steps 1 to 3: disabled check, scope and event processors, beforeSend
        guard let preparedEvent = prepareEvent(
            event,
            scope: scope,
            alwaysAttachStacktrace: alwaysAttachStacktrace,
            isFatalEvent: isFatalEvent,
            hint: hint
        ) else {
            return SentryId.empty
        }

        // Step 4: session update
        let session = updateSession(sessionUpdate)

        // Step 5: sampling
        let isSampledOut = Self.isErrorEvent(preparedEvent) && isSampled(options.sampleRate)
        if isSampledOut {
            SentrySDKLog.debug("Event got sampled, will not send the event")
            recordLostEvent(.error, reason: .sampleRate)
        } else {
            notifyEventAccepted(preparedEvent)
        }

        if isFatalEvent {
            // Also for a sampled-out crash, because the last run still crashed.
            notifyLastRunCrashed(preparedEvent)
        }

        // Step 6: transport
        if isSampledOut {
            sendSessionOfSampledOutEvent(session, sessionUpdate: sessionUpdate)
            return SentryId.empty
        }

        if case .none = sessionUpdate {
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
        } else {
            sendEventWithSession(preparedEvent, session: session, scope: scope, attachments: hint.attachments)
        }

        return preparedEvent.eventId
    }

    /// Runs the handlers for events that passed all filters, such as capturing a replay.
    func notifyEventAccepted(_ event: Event) {
        SentryDependencyContainer.sharedInstance().globalEventProcessor.reportAccepted(event)
    }

    private func notifyLastRunCrashed(_ crashEvent: Event) {
        // We only want to call the callback once. It can occur that multiple crash events are about
        // to be sent.
        guard !SentrySDKInternal.lastRunStatusCalled else {
            return
        }
        SentrySDKInternal.lastRunStatusCalled = true

        options.onLastRunStatusDetermined?(.didCrash, crashEvent)
    }

    /// Sends the event together with the session, or only the event if there is no session or the
    /// session can't be sent.
    private func sendEventWithSession(_ event: Event, session: SentrySession?, scope: Scope, attachments: [Attachment]) {
        if event.isFatalEvent, let replay = event.context?["replay"] as? [String: Any] {
            scope.replayId = replay["replay_id"] as? String
        }

        let traceContext = getTraceState(
            event: event,
            scope: scope,
            currentScope: (event.isFatalEvent || event.isFromPreviousProcess) ? nil : currentScopeStorage.scope()
        )

        if let session, let releaseName = session.releaseName, !releaseName.isEmpty {
            transportAdapter.send(event, with: session, traceContext: traceContext, attachments: attachments)
            return
        }

        if session != nil {
            SentrySDKLog.debug(Self.dropSessionLogMessage)
        }
        transportAdapter.send(event: event, traceContext: traceContext, attachments: attachments)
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
