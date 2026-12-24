internal import _SentryPrivate
import Foundation

/// A single frame in a stack trace.
///
/// The Objective-C name is `SentryFrame`. This class is not open, so code outside the SDK
/// cannot subclass it or override its members.
@objc(SentryFrame)
@objcMembers
public class Frame: NSObject {

    /// Symbol address of the frame.
    public var symbolAddress: String?

    /// Filename is used only for reporting JS frames.
    public var fileName: String?

    /// Function name of the frame.
    public var function: String?

    /// Module of the frame, mostly unused.
    ///
    /// The generated header prints this property as `module_` because `module` is an
    /// Objective-C keyword. `@objc(module)` keeps `module` as the name in the API dump.
    @objc(module) public var module: String?

    /// Corresponding package.
    public var package: String?

    /// Image address of the image related to the frame.
    public var imageAddress: String?

    /// Set the platform for the individual frame, will use platform of the event.
    /// Mostly used for React Native crashes.
    public var platform: String?

    /// Instruction address of the frame in hex format.
    public var instructionAddress: String?

    /// Used for React Native, will be ignored for Cocoa frames.
    public var lineNumber: NSNumber?

    /// Used for React Native, will be ignored for Cocoa frames.
    public var columnNumber: NSNumber?

    /// Source code line at the error location. Mostly used for Godot errors.
    public var contextLine: String?

    /// Source code lines before the error location (up to 5 lines).
    /// Mostly used for Godot errors.
    public var preContext: [String]?

    /// Source code lines after the error location (up to 5 lines).
    /// Mostly used for Godot errors.
    public var postContext: [String]?

    /// Determines if the frame is in-app or not.
    public var inApp: NSNumber?

    /// Determines if the frame is the base of an async continuation.
    public var stackStart: NSNumber?

    /// A mapping of variables which were available within this frame.
    /// Mostly used for Godot errors.
    public var vars: [String: Any]?

    /// Creates an empty frame.
    ///
    /// The initializer is not `required`, so a subclass can call `init()` without
    /// adopting a required initializer.
    public override init() {
        super.init()
    }

    /// Serializes the frame into the Sentry payload dictionary.
    ///
    /// SPI keeps this out of the public snapshot. The method stays in the generated
    /// header so Objective-C callers can see it. `inApp` and `stackStart` are written
    /// as booleans. `vars` is sanitized the same way as the previous implementation.
    @_spi(Private) @objc public func serialize() -> [String: Any] {
        var serializedData: [String: Any] = [:]

        func set(_ key: String, _ value: Any?) {
            if let value {
                serializedData[key] = value
            }
        }

        set("symbol_addr", symbolAddress)
        set("filename", fileName)
        set("function", function)
        set("module", module)
        set("lineno", lineNumber)
        set("colno", columnNumber)
        set("package", package)
        set("image_addr", imageAddress)
        set("instruction_addr", instructionAddress)
        set("platform", platform)
        set("context_line", contextLine)
        set("pre_context", preContext)
        set("post_context", postContext)
        if let vars, let sanitized = sentry_sanitize_dictionary(vars as NSDictionary) {
            serializedData["vars"] = sanitized
        }
        if let inApp {
            serializedData["in_app"] = NSNumber(value: inApp.boolValue)
        }
        if let stackStart {
            serializedData["stack_start"] = NSNumber(value: stackStart.boolValue)
        }
        return serializedData
    }
}

extension SentrySpanInternal {
    /// Stack frames stored on the span.
    ///
    /// The Objective-C property is untyped because that header is visible to Swift.
    /// Callers keep using `frames`.
    var frames: [Frame]? {
        get {
            guard let framesObject else {
                return nil
            }
            return framesObject as? [Frame]
        }
        set {
            if let newValue {
                framesObject = newValue.map { $0 as Any }
            } else {
                framesObject = nil
            }
        }
    }
}
