import Foundation

/// Contains information about a loaded library in the process and the memory address.
///
/// Since 8.2.0, the SDK changed the debug image type from "apple" to "macho". For macho,
/// the SDK now sends `debugID` instead of `uuid`, and `codeFile` instead of `name`. For more
/// information check https://develop.sentry.dev/sdk/event-payloads/debugmeta/#mach-o-images.
///
/// This class is actually a debug image and should be renamed to `SentryDebugImage`.
/// https://develop.sentry.dev/sdk/event-payloads/debugmeta/#debug-images
@objc(SentryDebugMeta)
@objcMembers
open class DebugMeta: NSObject {

    /// Identifier of the dynamic library or executable.
    ///
    /// It is the value of the `LC_UUID` load command in the Mach header, formatted as UUID.
    open var debugID: String?

    /// Type of debug meta. Prefer `"macho"`. The previous value was `"apple"`.
    open var type: String?

    /// The size of the image in virtual memory.
    ///
    /// If missing, Sentry will assume that the image spans up to the next image, which might lead
    /// to invalid stack traces.
    open var imageSize: NSNumber?

    /// Memory address, at which the image is mounted in the virtual address space of the process.
    ///
    /// Should be a string in hex representation prefixed with "0x".
    open var imageAddress: String?

    /// Raw numeric memory address at which the image is mounted.
    ///
    /// This is the same value as ``imageAddress`` but as a `UInt64` instead of a hex string.
    open var imageAddressRaw: UInt64 = 0

    /// Preferred load address of the image in virtual memory, as declared in the headers of the
    /// image.
    ///
    /// When loading an image, the operating system may still choose to place it at a different
    /// address.
    open var imageVmAddress: String?

    /// Raw numeric preferred load address of the image in virtual memory.
    ///
    /// This is the same value as ``imageVmAddress`` but as a `UInt64` instead of a hex string.
    open var imageVmAddressRaw: UInt64 = 0

    /// Path to the binary image on disk.
    open var codeFile: String?

    /// Creates an empty debug meta value.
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
    /// Objective-C serializable category can see it, and `open` preserves overrides from outside
    /// this module. Raw address fields stay off the payload.
    @_spi(Private) @objc open func serialize() -> [String: Any] {
        var serializedData: [String: Any] = [:]
        set("debug_id", debugID, on: &serializedData)
        set("type", type, on: &serializedData)
        set("image_addr", imageAddress, on: &serializedData)
        set("image_size", imageSize, on: &serializedData)
        set("code_file", codeFile, on: &serializedData)
        set("image_vmaddr", imageVmAddress, on: &serializedData)
        return serializedData
    }
}

private func set(_ key: String, _ value: Any?, on data: inout [String: Any]) {
    if let value {
        data[key] = value
    }
}
