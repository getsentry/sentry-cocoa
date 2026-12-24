internal import _SentryPrivate
import Foundation

// Helpers that bridge `Any` coming from Objective-C to `SentryId` in Swift. Objective-C headers
// cannot name `SentryId`, so the imported methods return `Any`. These overloads give Swift callers
// the previous signatures and forward to the Objective-C methods, which is what `TestClient`
// overrides.

extension SentryClientInternal {
    @nonobjc @discardableResult
    func capture(event: Event) -> SentryId {
        sentryId(from: capture(event: event as Any))
    }

    @nonobjc @discardableResult
    func capture(event: Event, scope: Scope) -> SentryId {
        sentryId(from: capture(event: event as Any, scope: scope as Any))
    }

    @nonobjc @discardableResult
    func capture(error: Error) -> SentryId {
        sentryId(from: captureErrorObject(error))
    }

    @nonobjc @discardableResult
    func capture(error: Error, scope: Scope) -> SentryId {
        sentryId(from: capture(error: error, scope: scope as Any))
    }

    @nonobjc @discardableResult
    func capture(error: Error, scope: Scope, attachAllThreads: NSNumber?) -> SentryId {
        sentryId(from: capture(error: error, scope: scope as Any, attachAllThreads: attachAllThreads))
    }

    @nonobjc @discardableResult
    func capture(exception: NSException) -> SentryId {
        sentryId(from: captureExceptionObject(exception))
    }

    @nonobjc @discardableResult
    func capture(exception: NSException, scope: Scope) -> SentryId {
        sentryId(from: capture(exception: exception, scope: scope as Any))
    }

    @nonobjc @discardableResult
    func capture(exception: NSException, scope: Scope, attachAllThreads: NSNumber?) -> SentryId {
        sentryId(from: capture(exception: exception, scope: scope as Any, attachAllThreads: attachAllThreads))
    }

    @nonobjc @discardableResult
    func capture(message: String) -> SentryId {
        sentryId(from: captureMessageObject(message))
    }

    @nonobjc @discardableResult
    func capture(message: String, scope: Scope) -> SentryId {
        sentryId(from: capture(message: message, scope: scope as Any))
    }

    @nonobjc @discardableResult
    func capture(message: String, scope: Scope, attachAllThreads: NSNumber?) -> SentryId {
        sentryId(from: capture(message: message, scope: scope as Any, attachAllThreads: attachAllThreads))
    }

    @nonobjc @discardableResult
    func captureFatalEvent(_ event: Event, with scope: Scope) -> SentryId {
        sentryId(from: captureFatalEvent(event as Any, with: scope as Any))
    }

    @nonobjc @discardableResult
    func captureEventIncrementingSessionErrorCount(_ event: Event, with scope: Scope) -> SentryId {
        sentryId(from: captureEventIncrementingSessionErrorCount(event as Any, with: scope as Any))
    }

}

extension SentryHubInternal {
    @nonobjc @discardableResult
    func capture(event: Event) -> SentryId {
        sentryId(from: capture(event: event as Any))
    }

    @nonobjc @discardableResult
    func capture(event: Event, scope: Scope) -> SentryId {
        sentryId(from: capture(event: event as Any, scope: scope as Any))
    }

    @nonobjc @discardableResult
    func capture(event: Event, scope: Scope, hint: Hint) -> SentryId {
        sentryId(from: capture(event: event as Any, scope: scope as Any, hint: hint as Any))
    }

    @nonobjc @discardableResult
    func capture(error: Error) -> SentryId {
        sentryId(from: captureErrorObject(error))
    }

    @nonobjc @discardableResult
    func capture(error: Error, scope: Scope) -> SentryId {
        sentryId(from: capture(error: error, scope: scope as Any))
    }

    @nonobjc @discardableResult
    func capture(exception: NSException) -> SentryId {
        sentryId(from: captureExceptionObject(exception))
    }

    @nonobjc @discardableResult
    func capture(exception: NSException, scope: Scope) -> SentryId {
        sentryId(from: capture(exception: exception, scope: scope as Any))
    }

    @nonobjc @discardableResult
    func capture(message: String) -> SentryId {
        sentryId(from: captureMessageObject(message))
    }

    @nonobjc @discardableResult
    func capture(message: String, scope: Scope) -> SentryId {
        sentryId(from: capture(message: message, scope: scope as Any))
    }

    @nonobjc @discardableResult
    func captureErrorEvent(event: Event) -> SentryId {
        sentryId(from: captureErrorEvent(event: event as Any))
    }

    @nonobjc @discardableResult
    func captureError(_ error: Error, with scope: Scope, attachAllThreads: NSNumber?) -> SentryId {
        sentryId(from: captureError(error, with: scope as AnyObject, attachAllThreads: attachAllThreads))
    }

    @nonobjc @discardableResult
    func capture(_ exception: NSException, with scope: Scope, attachAllThreads: NSNumber?) -> SentryId {
        sentryId(from: capture(exception, with: scope as AnyObject, attachAllThreads: attachAllThreads))
    }

    @nonobjc @discardableResult
    func captureMessage(_ message: String, with scope: Scope, attachAllThreads: NSNumber?) -> SentryId {
        sentryId(from: captureMessage(message, with: scope as AnyObject, attachAllThreads: attachAllThreads))
    }

    @nonobjc @discardableResult
    func captureFatalEvent(
        _ event: Event,
        scope: Scope,
        preserveCrashedSessionOnFailure: Bool
    ) -> SentryId {
        sentryId(
            from: captureFatalEvent(
                event as AnyObject,
                scope: scope as AnyObject,
                preserveCrashedSessionOnFailure: preserveCrashedSessionOnFailure
            )
        )
    }
}

extension SentrySDKInternal {
    @nonobjc @discardableResult
    static func capture(event: Event) -> SentryId {
        sentryId(from: capture(event: event as Any))
    }

    @nonobjc @discardableResult
    static func capture(event: Event, scope: Scope) -> SentryId {
        sentryId(from: capture(event: event as Any, scope: scope as Any))
    }

    @nonobjc @discardableResult
    static func capture(event: Event, scope: Scope, hint: Hint) -> SentryId {
        sentryId(from: capture(event: event as Any, scope: scope as Any, hint: hint as Any))
    }

    @nonobjc @discardableResult
    static func capture(error: Error) -> SentryId {
        sentryId(from: captureErrorObject(error))
    }

    @nonobjc @discardableResult
    static func capture(error: Error, scope: Scope) -> SentryId {
        sentryId(from: capture(error: error, scope: scope as Any))
    }

    @nonobjc @discardableResult
    static func capture(error: Error, scope: Scope, hint: Hint) -> SentryId {
        sentryId(from: capture(error: error, scope: scope as Any, hint: hint as Any))
    }

    @nonobjc @discardableResult
    static func capture(exception: NSException) -> SentryId {
        sentryId(from: captureExceptionObject(exception))
    }

    @nonobjc @discardableResult
    static func capture(exception: NSException, scope: Scope) -> SentryId {
        sentryId(from: capture(exception: exception, scope: scope as Any))
    }

    @nonobjc @discardableResult
    static func capture(exception: NSException, scope: Scope, hint: Hint) -> SentryId {
        sentryId(from: capture(exception: exception, scope: scope as Any, hint: hint as Any))
    }

    @nonobjc @discardableResult
    static func capture(message: String) -> SentryId {
        sentryId(from: captureMessageObject(message))
    }

    @nonobjc @discardableResult
    static func capture(message: String, scope: Scope) -> SentryId {
        sentryId(from: capture(message: message, scope: scope as Any))
    }

    @nonobjc @discardableResult
    static func capture(message: String, scope: Scope, hint: Hint) -> SentryId {
        sentryId(from: capture(message: message, scope: scope as Any, hint: hint as Any))
    }
}
