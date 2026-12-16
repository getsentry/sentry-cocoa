#if hasFeature(CheckImplementationOnly)
@_implementationOnly import _SentryPrivate
#else
internal import _SentryPrivate
#endif
import Foundation

/// A single exception in a Sentry event.
@objc(SentryException)
@objcMembers
open class Exception: NSObject {

    /// The name of the exception.
    open var value: String?

    /// Type of the exception.
    open var type: String?

    /// Additional information about the exception.
    open var mechanism: Mechanism?

    /// Can be set to define the module.
    open var module: String?

    /// An optional value which refers to a thread in an event's threads.
    open var threadId: NSNumber?

    /// Stacktrace containing frames of this exception.
    open var stacktrace: SentryStacktrace?

    // Do not declare `init()`. Leaving it undeclared makes the generated header
    // mark both `-init` and `+new` unavailable. A `required` declaration leaves
    // `NSObject`'s `+new` callable.
    /// Creates an exception with a value and a type.
    ///
    /// At least one of value or type must be non-nil. This is asserted in debug builds.
    @objc public init(value: String?, type: String?) {
        assert(
            value != nil || type != nil,
            "SentryException requires at least one of value or type to be non-nil"
        )
        super.init()
        self.value = value
        self.type = type
    }

    /// Serializes the exception into the Sentry payload dictionary.
    ///
    /// SPI keeps this out of the public snapshot. The method stays in the
    /// generated header so the Objective-C serializable category can see it,
    /// and `open` preserves overrides from outside this module.
    @_spi(Private) @objc open func serialize() -> [String: Any] {
        serializeException()
    }

    private func serializeException() -> [String: Any] {
        var serializedData: [String: Any] = [:]
        set("value", value, on: &serializedData)
        set("type", type, on: &serializedData)
        set("mechanism", serializedObject(mechanism), on: &serializedData)
        set("module", module, on: &serializedData)
        set("thread_id", threadId, on: &serializedData)
        set("stacktrace", serializedObject(stacktrace), on: &serializedData)
        return serializedData
    }
}

private func set(_ key: String, _ value: Any?, on data: inout [String: Any]) {
    if let value {
        data[key] = value
    }
}

private func serializedObject(_ object: AnyObject?) -> Any? {
    (object as? SentryInternalSerializable)?.serialize()
}
