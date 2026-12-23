internal import _SentryPrivate
import Foundation

// MARK: - Sessions

extension SentryClient {

    @discardableResult func captureEventIncrementingSessionErrorCount(_ event: Event, with scope: Scope, alwaysAttachStacktrace: Bool, hint: Hint) -> SentryId {
        populateHintAttachments(hint, scope: scope, isFromPreviousProcess: event.isFromPreviousProcess)
        hint.attachments = processAttachments(forEvent: event, attachments: hint.attachments)
        guard let preparedEvent = prepareEvent(event, scope: scope, alwaysAttachStacktrace: alwaysAttachStacktrace, isFatalEvent: false, hint: hint) else {
            return SentryId.empty
        }

        let session = sessionDelegate?.incrementSessionErrors()
        return sendEvent(preparedEvent, session: session, scope: scope, hint: hint)
    }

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
}
