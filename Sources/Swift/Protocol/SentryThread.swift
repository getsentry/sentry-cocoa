#if hasFeature(CheckImplementationOnly)
@_implementationOnly import _SentryPrivate
#else
internal import _SentryPrivate
#endif
import Foundation

/// A thread captured for an event or a profile.
@objc(SentryThread)
@objcMembers
public class SentryThread: NSObject {

    /// Number of the thread.
    ///
    /// Can be nil for threads in recrash reports where the thread index is unavailable.
    @NSCopying public var threadId: NSNumber?

    /// Name of the thread, when one is available.
    public var name: String?

    /// Stacktrace captured for this thread.
    public var stacktrace: SentryStacktrace?

    /// Whether this thread crashed.
    @NSCopying public var crashed: NSNumber?

    /// Whether this was the current thread.
    @NSCopying public var current: NSNumber?

    /// Whether this was the main thread.
    @NSCopying public var isMain: NSNumber?

    // Do not declare `init()`. Leaving it undeclared makes the generated header
    // mark both `-init` and `+new` unavailable. A `required` declaration leaves
    // `NSObject`'s `+new` callable.
    /// Creates a thread with its id.
    ///
    /// - Parameter threadId: Thread index, or nil when that index is unavailable.
    @objc(initWithThreadId:)
    public init(threadId: NSNumber?) {
        super.init()
        // The initializer writes storage directly. Set the id afterwards so a
        // subclass override and the copy setter still observe it.
        setInitialThreadId(threadId)
    }

    private func setInitialThreadId(_ threadId: NSNumber?) {
        self.threadId = threadId
    }

    /// Serializes the thread into the Sentry payload dictionary.
    ///
    /// SPI keeps this out of the public snapshot. The method stays in the
    /// generated header so the Objective-C serializable category can see it.
    @_spi(Private) @objc public func serialize() -> [String: Any] {
        var serializedData: [String: Any] = ["id": threadId ?? NSNumber(value: 99)]
        setBool(crashed, for: "crashed", on: &serializedData)
        setBool(current, for: "current", on: &serializedData)
        if let name {
            serializedData["name"] = name
        }
        if let stacktrace {
            serializedData["stacktrace"] = stacktrace.serialize()
        }
        setBool(isMain, for: "main", on: &serializedData)
        return serializedData
    }
}

private func setBool(_ value: NSNumber?, for key: String, on data: inout [String: Any]) {
    if let value {
        data[key] = value.boolValue
    }
}
