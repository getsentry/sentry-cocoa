#if SWIFT_PACKAGE
@_spi(Private) @testable import SentrySwift
#else
@_spi(Private) @testable import Sentry
#endif
import Foundation

/// The v1 disk format, specified with literal offsets, tags, widths, and bytes. Do not derive
/// expected bytes from the SDK layout declarations: a reader and writer can drift together.
struct SentryMmapHangV1Fixture {
    let id = SentryHangPersistence.ID(rawValue: UUID(uuid: (0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88, 0x99, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF)))
    let createdAt = Date(timeIntervalSince1970: 1)
    let capacities = SentryHangPersistence.Capacities(images: 3, frames: 4, nodes: 4, stringBytes: 16)
    let firstImage = SentryHangPersistence.Image(
        path: "/é", debugUUID: UUID(uuid: (0xF0, 0xE1, 0xD2, 0xC3, 0xB4, 0xA5, 0x96, 0x87, 0x78, 0x69, 0x5A, 0x4B, 0x3C, 0x2D, 0x1E, 0x0F)),
        loadAddress: 0x0102_0304_0506_0000, size: 0x1000, preferredLoadAddress: nil
    )
    let secondImage = SentryHangPersistence.Image(path: "/b", debugUUID: nil, loadAddress: 0x3000, size: 0x2000, preferredLoadAddress: 0x4000)

    var files: [String: Data] {
        ["metadata.bin": metadata, "images.bin": images, "frames.bin": frames, "nodes.bin": nodes, "strings.bin": strings]
    }

    private var metadata: Data {
        mappedTestWords(1)
            + Data([0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88, 0x99, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF])
            + mappedTestWords(0x3FF0_0000_0000_0000)
    }

    private var images: Data {
        mappedTestWords(1, 64, 3, 2)
            // Path start, byte length, load address, size, preferred address, presence flags.
            + mappedTestWords(0, 3, 0x0102_0304_0506_0000, 0x1000, 0, 1)
            + Data([0xF0, 0xE1, 0xD2, 0xC3, 0xB4, 0xA5, 0x96, 0x87, 0x78, 0x69, 0x5A, 0x4B, 0x3C, 0x2D, 0x1E, 0x0F])
            + mappedTestWords(3, 2, 0x3000, 0x2000, 0x4000, 2)
            + Data(repeating: 0, count: 16 + 64)
    }

    private var frames: Data {
        mappedTestWords(2, 16, 4, 3)
            + mappedTestWords(0x0102_0304_0506_0708, 0, 0x2000, UInt64.max, 0x3100, 1)
            + Data(repeating: 0, count: 16)
    }

    private var nodes: Data {
        mappedTestWords(3, 32, 4, 3)
            // Frame index, parent tag, thread or parent index, exclusive sample count.
            + mappedTestWords(0, 0, 8, 0, 1, 1, 0, 2, 2, 0, UInt64.max, 1)
            + Data(repeating: 0, count: 32)
    }

    private var strings: Data {
        mappedTestWords(4, 1, 16, 5)
            + Data([0x2F, 0xC3, 0xA9, 0x2F, 0x62])
            + Data(repeating: 0, count: 11)
    }
}
