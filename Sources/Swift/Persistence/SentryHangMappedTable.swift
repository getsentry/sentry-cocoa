import Foundation

/// Fixed-capacity storage for one table. Recovery checks its header before exposing any records.
struct SentryHangMappedTable {
    private typealias Header = SentryHangFileLayout.TableHeader

    let file: SentryMappedBytes
    let capacity: Int
    private let stride: Int
    private let recoveredCount: Int?

    var count: Int {
        // Recovery validates the published count before exposing this table and retains the
        // validated value. Writable tables only publish counts that fit their capacity.
        recoveredCount ?? Int(file.counter(at: Header.Offset.committedCount))
    }

    init(creating directory: URL, layout: SentryHangFileLayout.Table, collectionID: SentryHangPersistence.ID, capacity: Int) throws {
        let size = try Self.byteCount(capacity: capacity, stride: layout.stride)
        let file = try SentryMappedBytes(creating: directory.appendingPathComponent(layout.file.fileName), byteCount: size)
        file.storeWord(layout.file.signature.word, at: Header.Offset.signature)
        file.storeWord(UInt64(layout.stride), at: Header.Offset.stride)
        file.storeWord(UInt64(capacity), at: Header.Offset.capacity)
        file.publishCounter(0, at: Header.Offset.committedCount)
        file.storeUUID(collectionID.rawValue, at: Header.Offset.collectionID)
        self.file = file
        self.capacity = capacity
        self.stride = layout.stride
        self.recoveredCount = nil
    }

    init(reading directory: URL, layout: SentryHangFileLayout.Table, collectionID: SentryHangPersistence.ID, maximumCapacity: Int) throws {
        let maximumSize = try Self.byteCount(capacity: maximumCapacity, stride: layout.stride)
        let file = try SentryMappedBytes(
            reading: directory.appendingPathComponent(layout.file.fileName),
            minimumByteCount: Header.byteCount,
            maximumByteCount: maximumSize
        )
        // Reject a different table, record width, or collection before using the layout to locate records.
        guard file.word(at: Header.Offset.signature) == layout.file.signature.word else {
            throw SentryHangMappedStorageError.invalidLayout
        }
        guard file.word(at: Header.Offset.stride) == UInt64(layout.stride) else {
            throw SentryHangMappedStorageError.invalidLayout
        }
        guard file.uuid(at: Header.Offset.collectionID) == collectionID.rawValue else {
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
        self.recoveredCount = Int(committedCount)
    }

    /// Converts an already validated index. String callers validate the full byte range and
    /// may pass the end index for an empty range.
    func offset(atValidatedIndex index: Int) -> Int {
        Header.byteCount + index * stride
    }

    func committedOffset(at index: Int) throws -> Int {
        guard index >= 0, index < count else {
            throw SentryHangMappedStorageError.invalidLayout
        }
        return offset(atValidatedIndex: index)
    }

    /// Writes one fixed-size record and publishes its index only after `write` succeeds.
    /// A failed write leaves the slot uncommitted. The caller must serialize appends.
    func append(_ write: (SentryMappedBytes, Int) throws -> Void) throws -> Int {
        let index = count
        guard index < capacity else {
            throw SentryHangPersistence.WriteError.capacityExceeded
        }
        try write(file, offset(atValidatedIndex: index))
        publishCount(index + 1)
        return index
    }

    func publishCount(_ count: Int) {
        file.publishCounter(UInt64(count), at: Header.Offset.committedCount)
    }

    private static func byteCount(capacity: Int, stride: Int) throws -> Int {
        let (bodyBytes, multiplicationOverflow) = capacity.multipliedReportingOverflow(by: stride)
        let (size, additionOverflow) = bodyBytes.addingReportingOverflow(Header.byteCount)
        guard capacity >= 0, !multiplicationOverflow, !additionOverflow else {
            throw SentryHangMappedStorageError.invalidCapacity
        }
        return size
    }
}
