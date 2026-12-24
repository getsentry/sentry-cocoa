internal import _SentryPrivate
import Foundation

/// A stack trace containing frames and register values.
@objc(SentryStacktrace)
@objcMembers
public class SentryStacktrace: NSObject, Decodable {

    /// All frames in the stack trace.
    public var frames: [Frame]

    /// Register values captured with the stack trace.
    public var registers: [String: String]

    /// Whether an external signal triggered this stack trace as a snapshot.
    @NSCopying public var snapshot: NSNumber?

    // Leave the parameterless `init()` undeclared so the generated Objective-C
    // header marks both `-init` and `+new` unavailable. The required Decodable
    // initializer is not representable in Objective-C and does not change this.
    /// Creates a stack trace with frames and registers.
    @objc(initWithFrames:registers:)
    public init(frames: [Frame], registers: [String: String]) {
        self.frames = frames
        self.registers = registers
        super.init()
    }

    /// Creates a stack trace by decoding it from the supplied decoder.
    required public convenience init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let frames = try container.decodeIfPresent([FrameDecodable].self, forKey: .frames) ?? []
        let registers = try container.decodeIfPresent([String: String].self, forKey: .registers) ?? [:]

        self.init(frames: frames, registers: registers)
        snapshot = try container.decodeIfPresent(NSNumberDecodableWrapper.self, forKey: .snapshot)?.value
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

    private enum CodingKeys: String, CodingKey {
        case frames
        case registers
        case snapshot
    }
}

extension SentryStacktrace {
    static func decode(from data: Data) -> SentryStacktrace? {
        decodeFromJSONData(jsonData: data)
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
        sentryStacktrace(from: buildStacktraceFromFramesObject(frames.map { $0 as Any }))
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
