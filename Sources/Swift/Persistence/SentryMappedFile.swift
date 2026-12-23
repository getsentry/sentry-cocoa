import Darwin
import Foundation

/// Owns a fixed-length shared file mapping. The descriptor can close once the mapping exists.
/// The OS writes dirty pages back on its own schedule, so this is not a durability guarantee.
final class SentryMappedFile {
    enum MappingError: Error {
        case invalidSizeOrFileType
    }

    let byteCount: Int
    /// Valid until the mapping is released. Access must stay in bounds and respect its protection.
    let address: UnsafeMutableRawPointer

    init(creating url: URL, byteCount: Int) throws {
        guard byteCount > 0 else { throw MappingError.invalidSizeOrFileType }
        // Exclusive creation protects existing files from preallocation or truncation. Neither
        // open path follows a symlink at the final component or inherits its descriptor on exec.
        let descriptor = open(url.path, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, mode_t(S_IRUSR | S_IWUSR))
        guard descriptor >= 0 else { throw Self.ioError() }
        defer { _ = close(descriptor) }

        // Reserve all requested blocks from the new file's physical EOF. They need not be
        // contiguous, but extending a sparse file alone can fault when a mapped page is dirtied.
        var allocation = fstore_t(
            fst_flags: UInt32(F_ALLOCATEALL),
            fst_posmode: F_PEOFPOSMODE,
            fst_offset: 0,
            fst_length: off_t(byteCount),
            fst_bytesalloc: 0
        )
        guard fcntl(descriptor, F_PREALLOCATE, &allocation) != -1 else { throw Self.ioError() }
        guard allocation.fst_bytesalloc >= off_t(byteCount) else { throw POSIXError(.ENOSPC) }
        guard ftruncate(descriptor, off_t(byteCount)) == 0 else { throw Self.ioError() }

        self.address = try Self.map(descriptor, byteCount: byteCount, protection: PROT_READ | PROT_WRITE)
        self.byteCount = byteCount
    }

    convenience init(reading url: URL, minimumByteCount: Int, maximumByteCount: Int) throws {
        try self.init(opening: url, minimumByteCount: minimumByteCount, maximumByteCount: maximumByteCount, access: .readOnly)
    }

    convenience init(updating url: URL, minimumByteCount: Int, maximumByteCount: Int) throws {
        try self.init(opening: url, minimumByteCount: minimumByteCount, maximumByteCount: maximumByteCount, access: .readWrite)
    }

    private enum Access {
        case readOnly
        case readWrite
    }

    private init(opening url: URL, minimumByteCount: Int, maximumByteCount: Int, access: Access) throws {
        // Opening a FIFO can block before fstat has a chance to reject it.
        let flags = access == .readWrite ? O_RDWR : O_RDONLY
        let descriptor = open(url.path, flags | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { throw Self.ioError() }
        defer { _ = close(descriptor) }

        var info = stat()
        guard fstat(descriptor, &info) == 0 else { throw Self.ioError() }
        guard (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG), let byteCount = Int(exactly: info.st_size),
              byteCount > 0, byteCount >= minimumByteCount, byteCount <= maximumByteCount else {
            throw MappingError.invalidSizeOrFileType
        }
        let protection = access == .readWrite ? PROT_READ | PROT_WRITE : PROT_READ
        self.address = try Self.map(descriptor, byteCount: byteCount, protection: protection)
        self.byteCount = byteCount
    }

    deinit {
        munmap(address, byteCount)
    }

    private static func map(_ descriptor: Int32, byteCount: Int, protection: Int32) throws -> UnsafeMutableRawPointer {
        // MAP_SHARED writes into the file cache instead of creating private copy-on-write pages.
        let region = mmap(nil, byteCount, protection, MAP_SHARED, descriptor, 0)
        guard let region, region != MAP_FAILED else { throw ioError() }
        return region
    }

    private static func ioError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
