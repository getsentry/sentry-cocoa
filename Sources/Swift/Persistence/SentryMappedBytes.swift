internal import _SentryPrivate
import Foundation

/// Little-endian scalar and byte access over a fixed-size mapping. The caller defines the
/// record layout and must validate the bounds and alignment of every offset.
struct SentryMappedBytes {
    private let mapping: SentryMappedFile

    var byteCount: Int { mapping.byteCount }

    init(creating url: URL, byteCount: Int) throws {
        mapping = try SentryMappedFile(creating: url, byteCount: byteCount)
    }

    init(reading url: URL, minimumByteCount: Int, maximumByteCount: Int) throws {
        mapping = try SentryMappedFile(reading: url, minimumByteCount: minimumByteCount, maximumByteCount: maximumByteCount)
    }

    func word(at offset: Int) -> UInt64 {
        UInt64(littleEndian: mapping.address.load(fromByteOffset: offset, as: UInt64.self))
    }

    func storeWord(_ value: UInt64, at offset: Int) {
        mapping.address.storeBytes(of: value.littleEndian, toByteOffset: offset, as: UInt64.self)
    }

    func counter(at offset: Int) -> UInt64 {
        UInt64(littleEndian: sentry_mappedLoadCounter(mapping.address.advanced(by: offset).assumingMemoryBound(to: UInt64.self)))
    }

    func publishCounter(_ value: UInt64, at offset: Int) {
        sentry_mappedStoreCounter(mapping.address.advanced(by: offset).assumingMemoryBound(to: UInt64.self), value.littleEndian)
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
