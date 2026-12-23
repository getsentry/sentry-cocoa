import Foundation

/// Disk-backed storage for one hang. The manager owns the writer and serializes whole stack
/// observations. Only start recovery after that writer has stopped or its process has ended.
final class SentryMmapHangPersistence: SentryHangPersistenceBackend {
    struct Files {
        let metadata: Metadata
        let episode: SentryHangMappedEpisodeBytes
        let images: SentryHangMappedTable
        let frames: SentryHangMappedTable
        let nodes: SentryHangMappedTable
        let strings: SentryHangMappedTable

        var recordCapacities: SentryHangPersistence.RecordCapacities {
            .init(images: images.capacity, frames: frames.capacity, nodes: nodes.capacity)
        }

        init(
            creating directory: URL,
            id: SentryHangPersistence.ID,
            createdAt: Date,
            sdkVersion: String,
            capacities: SentryHangPersistence.Capacities
        ) throws {
            episode = try .init(creating: directory)
            images = try .init(creating: directory, layout: Image.fileLayout, collectionID: id, capacity: capacities.records.images)
            frames = try .init(creating: directory, layout: Frame.fileLayout, collectionID: id, capacity: capacities.records.frames)
            nodes = try .init(creating: directory, layout: Node.fileLayout, collectionID: id, capacity: capacities.records.nodes)
            strings = try .init(creating: directory, layout: Strings.tableLayout, collectionID: id, capacity: capacities.stringBytes)

            metadata = try Metadata.Writer().write(id: id, createdAt: createdAt, sdkVersion: sdkVersion, to: directory)
        }

        init(reading directory: URL, id: SentryHangPersistence.ID, maximumCapacities: SentryHangPersistence.Capacities) throws {
            metadata = try Metadata.Reader().read(from: directory, id: id)

            episode = try .init(reading: directory, collectionID: id)
            images = try .init(reading: directory, layout: Image.fileLayout, collectionID: id, maximumCapacity: maximumCapacities.records.images)
            frames = try .init(reading: directory, layout: Frame.fileLayout, collectionID: id, maximumCapacity: maximumCapacities.records.frames)
            nodes = try .init(reading: directory, layout: Node.fileLayout, collectionID: id, maximumCapacity: maximumCapacities.records.nodes)
            strings = try .init(reading: directory, layout: Strings.tableLayout, collectionID: id, maximumCapacity: maximumCapacities.stringBytes)
        }
    }

    private let files: Files

    init(
        id: SentryHangPersistence.ID,
        createdAt: Date,
        sdkVersion: String,
        capacities: SentryHangPersistence.Capacities,
        store: SentryHangCollectionStore
    ) throws {
        // If creation fails because the directory already exists, it is not ours to clean up.
        let directory = try store.createDirectory(for: id)
        do {
            self.files = try Files(creating: directory, id: id, createdAt: createdAt, sdkVersion: sdkVersion, capacities: capacities)
        } catch {
            store.removeDirectory(for: id)
            SentrySDKLog.error("Failed to initialize mapped hang collection \(id): \(error.localizedDescription)")
            throw error
        }
    }

    func publishEpisode(_ episode: SentryHangPersistence.Episode) throws {
        let writer = Episode.Writer(episode: files.episode)
        try writer.publish(episode)
    }

    static func readEpisode(id: SentryHangPersistence.ID, store: SentryHangCollectionStore) throws -> SentryHangPersistence.Episode? {
        guard let directory = store.existingDirectory(for: id) else { return nil }
        do {
            return try Episode.Reader().read(from: directory, id: id)
        } catch let error as POSIXError where error.code == .ENOENT {
            return nil
        }
    }

    static func markInferredFatal(id: SentryHangPersistence.ID, store: SentryHangCollectionStore) throws -> Bool {
        guard let directory = store.existingDirectory(for: id) else { return false }
        try Episode.markInferredFatal(in: directory, id: id)
        return true
    }

    static func readCreationDate(id: SentryHangPersistence.ID, store: SentryHangCollectionStore) throws -> Date? {
        guard let directory = store.existingDirectory(for: id) else { return nil }
        return try Metadata.Reader().read(from: directory, id: id).createdAt
    }

    func appendImage(_ image: SentryHangPersistence.Image) throws -> SentryHangPersistence.Image.ID {
        let writer = Image.Writer(imagesTable: files.images, stringsTable: files.strings)
        return try writer.append(image)
    }

    func appendFrame(_ frame: SentryHangPersistence.Frame) throws -> SentryHangPersistence.Frame.ID {
        let writer = Frame.Writer(table: files.frames)
        return try writer.append(frame)
    }

    func appendNode(_ identity: SentryHangPersistence.Node.Identity) throws -> SentryHangPersistence.Node.ID {
        let writer = Node.Writer(table: files.nodes)
        return try writer.append(identity)
    }

    func recordSample(endingAt terminalNodeID: SentryHangPersistence.Node.ID) throws {
        let writer = Node.Writer(table: files.nodes)
        try writer.recordSample(endingAt: terminalNodeID)
    }

    var recordCapacities: SentryHangPersistence.RecordCapacities { files.recordCapacities }
}
