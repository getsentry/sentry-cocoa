internal import _SentryPrivate
import Foundation

/// A stack trace containing frames and register values.
///
/// Callers outside the SDK cannot subclass this type.
@objc(SentryStacktrace)
@objcMembers
public class SentryStacktrace: NSObject {

    /// All frames in the stack trace.
    public var frames: [Frame]

    /// Register values captured with the stack trace.
    public var registers: [String: String]

    /// Whether an external signal triggered this stack trace as a snapshot.
    @NSCopying public var snapshot: NSNumber?

    // Do not declare `init()`. Leaving it undeclared makes the generated header
    // mark both `-init` and `+new` unavailable. A `required` declaration leaves
    // `NSObject`'s `+new` callable.
    /// Creates a stack trace with frames and registers.
    @objc(initWithFrames:registers:)
    public init(frames: [Frame], registers: [String: String]) {
        self.frames = frames
        self.registers = registers
        super.init()
    }

    /// Drops one duplicated frame when the link register matches the frame before the last.
    public func fixDuplicateFrames() {
        guard frames.count >= 2,
            let linkRegister = registers["lr"],
            let instructionAddress = frames[frames.count - 2].instructionAddress,
            linkRegister == instructionAddress
        else {
            return
        }

        frames.remove(at: frames.count - 2)
        SentrySDKLog.debug("Found duplicate frame, removing one with link register")
    }

    /// Serializes the stack trace into the Sentry payload dictionary.
    ///
    /// SPI keeps this out of the public snapshot. The method stays in the
    /// generated header so Objective-C callers can see it.
    @_spi(Private) @objc public func serialize() -> [String: Any] {
        var serializedData: [String: Any] = [:]
        let serializedFrames = frames.compactMap { frame -> [AnyHashable: Any]? in
            let serialized = frame.serialize()
            return serialized.isEmpty ? nil : serialized
        }
        if !serializedFrames.isEmpty {
            serializedData["frames"] = serializedFrames
        }
        if !registers.isEmpty {
            serializedData["registers"] = registers
        }
        if let snapshot {
            serializedData["snapshot"] = NSNumber(value: snapshot.boolValue)
        }
        return serializedData
    }
}

// Decoding stays on this type without a Decodable conformance. A conformance on
// this public class is public, and a non-final class would make init(from:) required.
extension SentryStacktrace {
    static func decodeIfPresent<Key: CodingKey>(
        from container: KeyedDecodingContainer<Key>,
        forKey key: Key
    ) throws -> SentryStacktrace? {
        guard let payload = try container.decodeIfPresent(Payload.self, forKey: key) else {
            return nil
        }
        return payload.makeStacktrace()
    }

    static func decode(from data: Data) -> SentryStacktrace? {
        let payload: Payload? = decodeFromJSONData(jsonData: data)
        return payload?.makeStacktrace()
    }

    private struct Payload: Decodable {
        let frames: [FrameDecodable]
        let registers: [String: String]
        let snapshot: NSNumber?

        private enum CodingKeys: String, CodingKey {
            case frames
            case registers
            case snapshot
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            frames = try container.decodeIfPresent([FrameDecodable].self, forKey: .frames) ?? []
            registers = try container.decodeIfPresent([String: String].self, forKey: .registers) ?? [:]
            snapshot = try container.decodeIfPresent(NSNumberDecodableWrapper.self, forKey: .snapshot)?.value
        }

        func makeStacktrace() -> SentryStacktrace {
            let stacktrace = SentryStacktrace(frames: frames, registers: registers)
            stacktrace.snapshot = snapshot
            return stacktrace
        }
    }
}

extension SentryStacktraceBuilder {
    func buildStacktraceForCurrentThread() -> SentryStacktrace {
        sentryStacktrace(from: buildStacktraceForCurrentThreadObject())
    }

    func buildStacktraceForCurrentThreadAsyncUnsafe() -> SentryStacktrace? {
        buildStacktraceForCurrentThreadAsyncUnsafeObject() as? SentryStacktrace
    }

    func buildStackTrace(fromAddresses addresses: [NSNumber]) -> SentryStacktrace {
        sentryStacktrace(from: buildStackTraceFromAddressesObject(addresses))
    }

    class func buildStacktrace(fromFrames frames: [Frame]) -> SentryStacktrace {
        sentryStacktrace(from: buildStacktraceFromFramesObject(frames))
    }
}

private func sentryStacktrace(from object: Any?) -> SentryStacktrace {
    if let stacktrace = object as? SentryStacktrace {
        return stacktrace
    }
    SentrySDKLog.error(
        "Expected a SentryStacktrace and received \(String(describing: type(of: object as Any)))."
    )
    return SentryStacktrace(frames: [], registers: [:])
}
