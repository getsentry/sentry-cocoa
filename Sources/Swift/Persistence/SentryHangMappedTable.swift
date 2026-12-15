import Foundation

/// Header for each fixed-capacity table in format v1. All four words are little-endian UInt64s:
/// table kind, record stride, capacity and independently published committed count.
struct SentryHangMappedTable {
    enum Layout: UInt64 {
        case images = 1
        case frames = 2
        case nodes = 3
        case strings = 4

        var fileName: String {
            switch self {
            case .images: return "images.bin"
            case .frames: return "frames.bin"
            case .nodes: return "nodes.bin"
            case .strings: return "strings.bin"
            }
        }

        var stride: Int {
            switch self {
            case .images: return 64
            case .frames: return 16
            case .nodes: return 32
            case .strings: return 1
            }
        }
    }

    private enum Header {
        /// Size of the preamble. The first record or string byte begins immediately after it.
        static let byteCount = 32

        enum Offset {
            /// Format tag that prevents opening one table as another.
            static let kind = 0
            /// Distance in bytes between consecutive entries, including any padding.
            static let stride = 8
            /// Reserved number of entries, including those not yet written.
            static let capacity = 16
            /// Atomic number of entries visible to readers. Trailing entries are ignored.
            static let committedCount = 24
        }
    }

    let file: SentryMappedBytes
    let capacity: Int
    private let stride: Int

    var count: Int {
        // Recovery validates the published count before exposing this table, and writable
        // tables only publish counts that fit their capacity.
        Int(file.counter(at: Header.Offset.committedCount))
    }

    init(creating directory: URL, layout: Layout, capacity: Int) throws {
        let size = try Self.byteCount(capacity: capacity, stride: layout.stride)
        let file = try SentryMappedBytes(creating: directory.appendingPathComponent(layout.fileName), byteCount: size)
        file.storeWord(layout.rawValue, at: Header.Offset.kind)
        file.storeWord(UInt64(layout.stride), at: Header.Offset.stride)
        file.storeWord(UInt64(capacity), at: Header.Offset.capacity)
        file.publishCounter(0, at: Header.Offset.committedCount)
        self.file = file
        self.capacity = capacity
        self.stride = layout.stride
    }

    init(reading directory: URL, layout: Layout, maximumCapacity: Int) throws {
        let maximumSize = try Self.byteCount(capacity: maximumCapacity, stride: layout.stride)
        let file = try SentryMappedBytes(
            reading: directory.appendingPathComponent(layout.fileName), minimumByteCount: Header.byteCount, maximumByteCount: maximumSize
        )
        // Reject a different table kind or record width before using this layout to locate records.
        guard file.word(at: Header.Offset.kind) == layout.rawValue, file.word(at: Header.Offset.stride) == UInt64(layout.stride) else {
            throw SentryHangMappedStorageError.invalidLayout
        }
        guard let capacity = Int(exactly: file.word(at: Header.Offset.capacity)), capacity <= maximumCapacity else {
            throw SentryHangMappedStorageError.invalidLayout
        }
        let committedCount = file.counter(at: Header.Offset.committedCount)
        guard committedCount <= UInt64(capacity) else {
            throw SentryHangMappedStorageError.invalidLayout
        }
        let expectedSize = try Self.byteCount(capacity: capacity, stride: layout.stride)
        guard file.byteCount == expectedSize else {
            throw SentryHangMappedStorageError.invalidLayout
        }
        self.file = file
        self.capacity = capacity
        self.stride = layout.stride
    }

    func offset(at index: Int) -> Int {
        Header.byteCount + index * stride
    }

    func committedOffset(at index: Int) throws -> Int {
        guard index >= 0, index < count else { throw SentryHangMappedStorageError.invalidLayout }
        return offset(at: index)
    }

    func nextIndex() throws -> Int {
        let index = count
        guard index < capacity else { throw SentryHangPersistence.WriteError.capacityExceeded }
        return index
    }

    func publishCount(_ count: Int) {
        file.publishCounter(UInt64(count), at: Header.Offset.committedCount)
    }

    private static func byteCount(capacity: Int, stride: Int) throws -> Int {
        let (bodyBytes, multiplicationOverflow) = capacity.multipliedReportingOverflow(by: stride)
        let (size, additionOverflow) = bodyBytes.addingReportingOverflow(Header.byteCount)
        guard capacity >= 0, !multiplicationOverflow, !additionOverflow else { throw SentryHangMappedStorageError.invalidCapacity }
        return size
    }
}
