import Foundation

/// Durable episode evidence for the live hang profiler. Kept separate from the sample table ABI.
/// The store serializes writes and opens a reader after the original process has ended.
struct SentryMappedHangEpisode {
    static let filename = "episode.bin"

    private enum Header {
        static let version = 0
        static let generation = 8
        static let episodeID = 16
        static let runID = 32
        static let startedAt = 48
        static let byteCount = 56
    }

    private enum Slot {
        static let state = 0
        static let updatedAt = 8
        static let duration = 16
        static let profilingStartedAt = 24
        static let profilingEndedAt = 32
        static let foregroundEndedAt = 40
        static let backgroundedAt = 48
        static let recoveredAt = 56
        static let byteCount = 64
    }

    private static let version: UInt64 = 1
    private static let byteCount = Header.byteCount + 2 * Slot.byteCount
    private let bytes: SentryMappedBytes

    init(creating directory: URL) throws {
        bytes = try .init(creating: directory.appendingPathComponent(Self.filename), byteCount: Self.byteCount)
        bytes.storeWord(Self.version, at: Header.version)
    }

    func publish(_ record: SentryAppHangRecord) {
        let previous = bytes.counter(at: Header.generation)
        if previous == 0 {
            guard let runID = UUID(uuidString: record.runId.rawValue) else { return }
            bytes.storeUUID(record.id, at: Header.episodeID)
            bytes.storeUUID(runID, at: Header.runID)
            bytes.storeWord(Self.dateBits(record.startedAt), at: Header.startedAt)
        }
        let generation = previous &+ 1
        let slot = Self.slotOffset(generation)
        bytes.storeWord(record.state.rawValue, at: slot + Slot.state)
        bytes.storeWord(Self.dateBits(record.updatedAt), at: slot + Slot.updatedAt)
        bytes.storeWord(record.duration.bitPattern, at: slot + Slot.duration)
        bytes.storeWord(Self.dateBits(record.timing.profilingStartedAt), at: slot + Slot.profilingStartedAt)
        bytes.storeWord(Self.dateBits(record.timing.profilingEndedAt), at: slot + Slot.profilingEndedAt)
        bytes.storeWord(Self.dateBits(record.timing.foregroundObservationEndedAt), at: slot + Slot.foregroundEndedAt)
        bytes.storeWord(Self.dateBits(record.timing.backgroundedAt), at: slot + Slot.backgroundedAt)
        bytes.storeWord(Self.dateBits(record.timing.recoveryObservedAt), at: slot + Slot.recoveredAt)
        // If the process dies mid-update, recovery still sees the previously committed slot.
        bytes.publishCounter(generation, at: Header.generation)
    }

    static func read(in directory: URL, id: SentryHangPersistence.ID, context: SentryAppHangRecord.Context) throws -> SentryAppHangRecord? {
        let bytes = try SentryMappedBytes(reading: directory.appendingPathComponent(filename), minimumByteCount: byteCount, maximumByteCount: byteCount)
        guard bytes.word(at: Header.version) == version else { throw SentryHangMappedStorageError.unsupportedVersion }
        let generation = bytes.counter(at: Header.generation)
        guard generation != 0 else { return nil }
        let slot = slotOffset(generation)
        let duration = Double(bitPattern: bytes.word(at: slot + Slot.duration))
        guard bytes.uuid(at: Header.episodeID) == id.rawValue,
              let startedAt = try readDate(bytes, at: Header.startedAt),
              let updatedAt = try readDate(bytes, at: slot + Slot.updatedAt),
              let state = SentryAppHangRecord.State(rawValue: bytes.word(at: slot + Slot.state)),
              duration.isFinite, duration >= 0 else { throw SentryHangMappedStorageError.invalidLayout }
        let timing = try SentryAppHangRecord.Timing(
            profilingStartedAt: readDate(bytes, at: slot + Slot.profilingStartedAt),
            profilingEndedAt: readDate(bytes, at: slot + Slot.profilingEndedAt),
            foregroundObservationEndedAt: readDate(bytes, at: slot + Slot.foregroundEndedAt),
            backgroundedAt: readDate(bytes, at: slot + Slot.backgroundedAt),
            recoveryObservedAt: readDate(bytes, at: slot + Slot.recoveredAt)
        )
        return .init(id: id.rawValue, runId: .init(rawValue: bytes.uuid(at: Header.runID).uuidString), startedAt: startedAt,
                     updatedAt: updatedAt, duration: duration, state: state, context: context, timing: timing)
    }

    private static func dateBits(_ date: Date?) -> UInt64 {
        date?.timeIntervalSince1970.bitPattern ?? Double.nan.bitPattern
    }

    private static func readDate(_ bytes: SentryMappedBytes, at offset: Int) throws -> Date? {
        let bits = bytes.word(at: offset)
        if bits == Double.nan.bitPattern { return nil }
        let seconds = Double(bitPattern: bits)
        guard seconds.isFinite else { throw SentryHangMappedStorageError.invalidLayout }
        return Date(timeIntervalSince1970: seconds)
    }

    private static func slotOffset(_ generation: UInt64) -> Int {
        Header.byteCount + Int(generation & 1) * Slot.byteCount
    }
}
