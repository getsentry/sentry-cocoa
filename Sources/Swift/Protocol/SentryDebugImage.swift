import Foundation

/// Contains information about a loaded library in the process and the memory address.
///
/// Since 8.2.0, the SDK changed the debug image type from "apple" to "macho". For macho,
/// the SDK now sends `debugID` instead of `uuid`, and `codeFile` instead of `name`. For more
/// information check https://develop.sentry.dev/sdk/event-payloads/debugmeta/#mach-o-images.
///
/// See https://develop.sentry.dev/sdk/event-payloads/debugmeta/#debug-images.
@objc(SentryDebugImage)
@objcMembers
public class DebugImage: NSObject, Decodable {

    private enum CodingKeys: String, CodingKey {
        case debugID = "debug_id"
        case type
        case imageSize = "image_size"
        case imageAddress = "image_addr"
        case imageVmAddress = "image_vmaddr"
        case codeFile = "code_file"
    }

    /// Identifier of the dynamic library or executable.
    ///
    /// It is the value of the `LC_UUID` load command in the Mach header, formatted as UUID.
    public var debugID: String?

    /// Type of the debug image. Prefer `"macho"`. The previous value was `"apple"`.
    public var type: String?

    /// The size of the image in virtual memory.
    ///
    /// If missing, Sentry will assume that the image spans up to the next image, which might lead
    /// to invalid stack traces.
    public var imageSize: NSNumber?

    /// Memory address, at which the image is mounted in the virtual address space of the process.
    ///
    /// Should be a string in hex representation prefixed with "0x".
    public var imageAddress: String?

    /// Raw numeric memory address at which the image is mounted.
    ///
    /// This is the same value as ``imageAddress`` but as a `UInt64` instead of a hex string.
    public var imageAddressRaw: UInt64 = 0

    /// Preferred load address of the image in virtual memory, as declared in the headers of the
    /// image.
    ///
    /// When loading an image, the operating system may still choose to place it at a different
    /// address.
    public var imageVmAddress: String?

    /// Raw numeric preferred load address of the image in virtual memory.
    ///
    /// This is the same value as ``imageVmAddress`` but as a `UInt64` instead of a hex string.
    public var imageVmAddressRaw: UInt64 = 0

    /// Path to the binary image on disk.
    public var codeFile: String?

    /// Creates a debug image with no fields set. Initializer isn't `required` since that would leave Objective-C's `+new` callable.
    @objc public override init() {
        super.init()
    }

    /// Creates a debug image by decoding it from the supplied decoder.
    ///
    /// The payload doesn't contain the raw addresses, so they keep their default value.
    public required init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        debugID = try container.decodeIfPresent(String.self, forKey: .debugID)
        type = try container.decodeIfPresent(String.self, forKey: .type)
        imageSize = try container.decodeIfPresent(NSNumberDecodableWrapper.self, forKey: .imageSize)?.value
        imageAddress = try container.decodeIfPresent(String.self, forKey: .imageAddress)
        imageVmAddress = try container.decodeIfPresent(String.self, forKey: .imageVmAddress)
        codeFile = try container.decodeIfPresent(String.self, forKey: .codeFile)

        super.init()
    }

    /// Unavailable. Allocate with ``init()``.
    @available(*, unavailable)
    @objc public override class func new() -> Self {
        fatalError()
    }

    /// Serializes the debug image into the Sentry payload dictionary.
    ///
    /// `@_spi(Private)` keeps `serialize()` out of the published API dump, and `@objc` leaves it visible to the Objective-C category that calls it. `imageAddressRaw` and `imageVmAddressRaw` are not written into the payload.
    @_spi(Private) @objc public func serialize() -> [String: Any] {
        var serializedData: [String: Any] = [:]
        serializedData.setIfNotNil("debug_id", debugID)
        serializedData.setIfNotNil("type", type)
        serializedData.setIfNotNil("image_addr", imageAddress)
        serializedData.setIfNotNil("image_size", imageSize)
        serializedData.setIfNotNil("code_file", codeFile)
        serializedData.setIfNotNil("image_vmaddr", imageVmAddress)
        return serializedData
    }
}

private extension Dictionary where Key == String, Value == Any {
    mutating func setIfNotNil(_ key: String, _ value: Any?) {
        if let value {
            self[key] = value
        }
    }
}

/// Deprecated name of ``DebugImage``.
@available(*, deprecated, renamed: "DebugImage")
public typealias DebugMeta = DebugImage
