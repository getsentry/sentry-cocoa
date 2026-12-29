internal import _SentryPrivate
import Foundation

// MARK: - Feedback

extension SentryClient {

    func captureSerializedFeedback(_ serializedFeedback: [String: Any], withEventId feedbackEventId: String, attachments feedbackAttachments: [Attachment], scope: Scope, currentScope: Scope?) {
        guard !isDisabled else {
            logDisabledMessage()
            return
        }

        let feedbackEvent = Event()
        feedbackEvent.eventId = SentryId(uuidString: feedbackEventId)
        feedbackEvent.type = SentryEnvelopeItemTypes.feedback

        var feedback = Contexts.Feedback(serializedFeedback)
        if feedback.replayId == nil {
            feedback.replayId = (currentScope?.replayId ?? scope.replayId).flatMap(SentryId.init(validating:))
        }
        var context = Contexts()
        context.feedback = feedback
        if let replayId = feedback.replayId {
            var replay = Contexts.Replay()
            replay.replayId = replayId
            context.replay = replay
        }
        feedbackEvent.context = context

        guard let preparedEvent = prepareEvent(
            feedbackEvent,
            scope: scope,
            alwaysAttachStacktrace: false,
            isFatalEvent: false,
            currentScope: currentScope,
            hint: Hint()
        ) else {
            return
        }

        // Validate the final feedback payload after event processing and before transport.
        guard Self.isValidFeedbackEvent(preparedEvent) else {
            SentrySDKLog.error("Feedback payload is invalid and will not be sent.")
            recordLostEvent(.feedback, reason: .insufficientData)
            return
        }

        let traceContext = getTraceState(event: preparedEvent, scope: scope, currentScope: currentScope)

        var allAttachments = scope.attachments
        for attachment in currentScope?.attachments ?? [] where !allAttachments.contains(where: { $0 === attachment }) {
            allAttachments.append(attachment)
        }
        let processedAttachments = processAttachments(forEvent: preparedEvent, attachments: allAttachments)

        transportAdapter.send(
            event: preparedEvent,
            traceContext: traceContext,
            attachments: processedAttachments + feedbackAttachments,
            additionalEnvelopeItems: []
        )
    }

    static func isValidFeedbackEvent(_ event: Event) -> Bool {
        guard let feedback = event.context?.feedback else {
            return false
        }

        guard let message = feedback.message, SentryFeedbackValidator.isValidMessage(message) else {
            return false
        }

        return feedback.hasValidAssociatedEventId
    }
}
