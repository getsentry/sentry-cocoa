import Foundation

/// Fixed-size mapping for one episode header and two alternating checkpoint slots.
struct SentryHangMappedEpisodeBytes {
    private typealias Episode = SentryMmapHangPersistence.Episode
    private typealias Header = Episode.HeaderLayout

    private static let layout = Episode.fileLayout

    let file: SentryMappedBytes

    init(creating directory: URL) throws {
        file = try .init(creating: directory.appendingPathComponent(Self.layout.fileName), byteCount: Episode.byteCount)
        file.publishCounter(0, at: Header.Offset.generation)
        file.publishCounter(Self.layout.signature.word, at: Header.Offset.signature)
    }

    init(reading directory: URL, collectionID: SentryHangPersistence.ID) throws {
        file = try .init(
            reading: directory.appendingPathComponent(Self.layout.fileName),
            minimumByteCount: Header.byteCount,
            maximumByteCount: Episode.byteCount
        )
        try validate(collectionID: collectionID)
    }

    init(updating directory: URL, collectionID: SentryHangPersistence.ID) throws {
        file = try .init(
            updating: directory.appendingPathComponent(Self.layout.fileName),
            minimumByteCount: Header.byteCount,
            maximumByteCount: Episode.byteCount
        )
        try validate(collectionID: collectionID)
    }

    private func validate(collectionID: SentryHangPersistence.ID) throws {
        guard file.counter(at: Header.Offset.signature) == Self.layout.signature.word else {
            throw SentryHangMappedStorageError.unsupportedVersion
        }
        guard file.byteCount == Episode.byteCount else { throw SentryHangMappedStorageError.invalidLayout }
        // The first checkpoint publishes the episode ID together with its generation.
        if file.counter(at: Header.Offset.generation) != 0, file.uuid(at: Header.Offset.episodeID) != collectionID.rawValue {
            throw SentryHangMappedStorageError.invalidLayout
        }
    }
}
