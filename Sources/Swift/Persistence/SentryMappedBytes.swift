internal import _SentryPrivate
import Foundation

/// Little-endian scalar and byte access over a fixed-size mapping. The caller defines the
/// record layout and must validate the bounds and alignment of every offset.
struct SentryMappedBytes {
    /// A word is an eight-byte `UInt64` on every architecture.
    static let bytesPerWord = MemoryLayout<UInt64>.size

    /// UUIDs occupy 16 raw bytes, matching the layout of `uuid_t`.
    static let bytesPerUuid = MemoryLayout<uuid_t>.size

    private let mapping: SentryMappedFile

    var byteCount: Int { mapping.byteCount }

    init(creating url: URL, byteCount: Int) throws {
        mapping = try SentryMappedFile(creating: url, byteCount: byteCount)
    }

    init(reading url: URL, minimumByteCount: Int, maximumByteCount: Int) throws {
        mapping = try SentryMappedFile(reading: url, minimumByteCount: minimumByteCount, maximumByteCount: maximumByteCount)
    }

    init(updating url: URL, minimumByteCount: Int, maximumByteCount: Int) throws {
        mapping = try SentryMappedFile(updating: url, minimumByteCount: minimumByteCount, maximumByteCount: maximumByteCount)
    }

    func word(at offset: Int) -> UInt64 {
        UInt64(littleEndian: mapping.address.load(fromByteOffset: offset, as: UInt64.self))
    }

    func storeWord(_ value: UInt64, at offset: Int) {
        mapping.address.storeBytes(of: value.littleEndian, toByteOffset: offset, as: UInt64.self)
    }

    func byte(at offset: Int) -> UInt8 {
        mapping.address.load(fromByteOffset: offset, as: UInt8.self)
    }

    func storeByte(_ value: UInt8, at offset: Int) {
        mapping.address.storeBytes(of: value, toByteOffset: offset, as: UInt8.self)
    }

    func counter(at offset: Int) -> UInt64 {
        UInt64(littleEndian: sentry_mappedLoadCounter(counterAddress(at: offset)))
    }

    func publishCounter(_ value: UInt64, at offset: Int) {
        sentry_mappedStoreCounter(counterAddress(at: offset), value.littleEndian)
    }

    private func counterAddress(at offset: Int) -> UnsafeMutablePointer<UInt64> {
        // mmap returns raw memory. Bind only the aligned word passed to the C atomic helpers.
        mapping.address.advanced(by: offset).bindMemory(to: UInt64.self, capacity: 1)
    }

    func uuid(at offset: Int) -> UUID {
        UUID(uuid: mapping.address.load(fromByteOffset: offset, as: uuid_t.self))
    }

    func storeUUID(_ value: UUID, at offset: Int) {
        withUnsafeBytes(of: value.uuid) { [self] in storeBytes($0, at: offset) }
    }

    /// Borrows bytes without copying them. The buffer must not escape `body`.
    func withBytes<Result>(at offset: Int, count: Int, _ body: (UnsafeRawBufferPointer) throws -> Result) rethrows -> Result {
        let bytes = UnsafeRawBufferPointer(start: mapping.address.advanced(by: offset), count: count)
        return try withExtendedLifetime(mapping) { try body(bytes) }
    }

    func storeBytes(_ bytes: UnsafeRawBufferPointer, at offset: Int) {
        guard let source = bytes.baseAddress, !bytes.isEmpty else { return }
        mapping.address.advanced(by: offset).copyMemory(from: source, byteCount: bytes.count)
    }
}
