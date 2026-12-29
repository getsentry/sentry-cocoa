// swiftlint:disable missing_docs
internal import _SentryPrivate
import Foundation

/// Builds the events the client captures for an `NSError` or an `NSException`.
@objc @_spi(Private) public final class SentryErrorEventBuilder: NSObject {

    @objc public static func buildExceptionEvent(_ exception: NSException) -> Event {
        let event = Event(level: .error)
        event.exceptions = [Exception(value: exception.reason, type: exception.name.rawValue)]

        setUserInfo(exception.userInfo, on: event)
        return event
    }

    @objc public static func buildErrorEvent(_ error: NSError) -> Event {
        let event = Event(error: error)

        // Flatten any recursive description of underlying errors into a list, to ultimately report
        // them as a list of exceptions with error mechanisms, sorted oldest to newest (so, the leaf
        // node underlying error as oldest, with the root as the newest).
        var errors = [error]
        var underlyingError = underlyingError(of: error)
        while let nextError = underlyingError {
            errors.append(nextError)
            underlyingError = self.underlyingError(of: nextError)
        }

        event.exceptions = errors.reversed().map { exception(for: $0) }

        // Once the UI displays the mechanism data we can remove the userInfo from the event.context
        // using only the root error's userInfo.
        setUserInfo(sentry_sanitize_dictionary(error.userInfo as NSDictionary) as? [AnyHashable: Any], on: event)

        return event
    }

    private static func underlyingError(of error: NSError) -> NSError? {
        guard let value = error.userInfo[NSUnderlyingErrorKey] else {
            return nil
        }
        guard let underlyingError = value as? NSError else {
            SentrySDKLog.warning("Invalid value for NSUnderlyingErrorKey in user info. Data at key: \(value). Class type: \(type(of: value as AnyObject)).")
            return nil
        }
        return underlyingError
    }

    private static func exception(for error: NSError) -> Exception {
        // If the error has a debug description, use that.
        let customExceptionValue = error.userInfo[NSDebugDescriptionErrorKey]

        // SwiftNativeNSError is the subclass of NSError used to represent bridged native Swift
        // errors, see
        // https://github.com/apple/swift/blob/067e4ec50147728f2cb990dbc7617d66692c1554/stdlib/public/runtime/ErrorObject.mm#L63-L73
        var swiftErrorDescription: String?
        if NSStringFromClass(type(of: error)).contains("SwiftNativeNSError") {
            swiftErrorDescription = SwiftDescriptor.getSwiftErrorDescription(error)
        }

        let exceptionValue: String
        if let customExceptionValue {
            exceptionValue = "\(customExceptionValue) (Code: \(error.code))"
        } else if let swiftErrorDescription {
            exceptionValue = "\(swiftErrorDescription) (Code: \(error.code))"
        } else {
            exceptionValue = "Code: \(error.code)"
        }
        let exception = Exception(value: exceptionValue, type: error.domain)

        // Sentry uses the error domain and code on the mechanism for grouping
        let mechanism = Mechanism(type: "NSError")
        let mechanismMeta = MechanismContext()
        mechanismMeta.error = SentryNSError(domain: error.domain, code: error.code)
        mechanism.meta = mechanismMeta
        // The description of the error can be especially useful for error from swift that
        // use a simple enum.
        mechanism.desc = error.description
        mechanism.data = sentry_sanitize_dictionary(error.userInfo as NSDictionary) as? [String: Any]
        exception.mechanism = mechanism

        return exception
    }

    private static func setUserInfo(_ userInfo: [AnyHashable: Any]?, on event: Event) {
        guard let userInfo, !userInfo.isEmpty else {
            return
        }

        var context = event.context ?? [:]
        context.userInfo = sentry_sanitize_dictionary(userInfo as NSDictionary) as? [String: Any]
        event.context = context
    }
}
// swiftlint:enable missing_docs
