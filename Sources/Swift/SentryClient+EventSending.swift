internal import _SentryPrivate
import Foundation

// MARK: - Sending

extension SentryClient {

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
