internal import _SentryPrivate
import Foundation

// MARK: - Sessions

extension SentryClient {

    @discardableResult func captureEventIncrementingSessionErrorCount(_ event: Event, with scope: Scope, alwaysAttachStacktrace: Bool, hint: Hint) -> SentryId {
        captureThroughPipeline(event, scope: scope, alwaysAttachStacktrace: alwaysAttachStacktrace, sessionUpdate: .incrementErrors, hint: hint)
    }

    /// Applies the update and returns the session to send, if there is one.
    func updateSession(_ sessionUpdate: SessionUpdate) -> SentrySession? {
        switch sessionUpdate {
        case .none:
            return nil
        case .incrementErrors:
            return sessionDelegate?.incrementSessionErrors()
        case let .crashed(session):
            return session
        }
    }

    /// Sends the session on its own when its event got sampled out, so the event still counts toward
    /// release health.
    func sendSessionOfSampledOutEvent(_ session: SentrySession?, sessionUpdate: SessionUpdate) {
        guard let session else {
            return
        }

        // To save envelopes, only send an errored session when it was healthy before. Later updates
        // and the end of the session include the total error count.
        if case .incrementErrors = sessionUpdate, session.errors > 1 {
            return
        }

        capture(session: session)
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
