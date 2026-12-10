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
public class DebugImage: NSObject {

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

    /// Creates an empty debug image.
    ///
    /// This stays non-required. A `required` initializer would leave `NSObject`'s `+new` callable.
    @objc public override init() {
        super.init()
    }

    /// Unavailable. Allocate with ``init()``.
    @available(*, unavailable)
    @objc public override class func new() -> Self {
        fatalError()
    }

    /// Serializes the debug image into the Sentry payload dictionary.
    ///
    /// SPI keeps this out of the public snapshot. The method stays in the generated header so the
    /// Objective-C serializable category can see it. Raw address fields stay off the payload.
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
