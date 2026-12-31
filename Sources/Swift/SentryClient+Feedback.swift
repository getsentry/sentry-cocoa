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

        let replayId: Any? = serializedFeedback["replay_id"] ?? currentScope?.replayId ?? scope.replayId
        var feedbackContext = serializedFeedback
        feedbackContext["replay_id"] = replayId
        var context: [String: Any] = ["feedback": feedbackContext]
        if let replayId {
            context["replay"] = ["replay_id": replayId]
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

        notifyEventAccepted(preparedEvent)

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
