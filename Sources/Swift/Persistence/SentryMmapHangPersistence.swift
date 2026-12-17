import Foundation

/// Disk-backed storage for one hang. The caller owns the writer and serializes whole stack
/// observations. Only start recovery after that writer has stopped or its process has ended.
final class SentryMmapHangPersistence: SentryHangPersistenceBackend {
    private typealias Records = SentryHangPersistence

    struct Files {
        let metadata: SentryMappedBytes
        let images: SentryHangMappedTable
        let frames: SentryHangMappedTable
        let nodes: SentryHangMappedTable
        let strings: SentryHangMappedTable

        var recordCapacities: SentryHangPersistence.RecordCapacities {
            .init(images: images.capacity, frames: frames.capacity, nodes: nodes.capacity)
        }

        init(creating directory: URL, id: SentryHangPersistence.ID, createdAt: Date, capacities: SentryHangPersistence.Capacities) throws {
            images = try .init(creating: directory, layout: .images, capacity: capacities.records.images)
            frames = try .init(creating: directory, layout: .frames, capacity: capacities.records.frames)
            nodes = try .init(creating: directory, layout: .nodes, capacity: capacities.records.nodes)
            strings = try .init(creating: directory, layout: .strings, capacity: capacities.stringBytes)

            // Publish the format version last. A directory can exist before initialization is complete.
            metadata = try .init(creating: directory.appendingPathComponent(Metadata.name), byteCount: Metadata.byteCount)
            metadata.storeUUID(id.rawValue, at: Metadata.Offset.collectionID)
            metadata.storeWord(createdAt.timeIntervalSince1970.bitPattern, at: Metadata.Offset.createdAt)
            metadata.publishCounter(Metadata.version, at: Metadata.Offset.version)
        }

        init(reading directory: URL, id: SentryHangPersistence.ID, maximumCapacities: SentryHangPersistence.Capacities) throws {
            metadata = try Self.readMetadata(in: directory, id: id)
            images = try .init(reading: directory, layout: .images, maximumCapacity: maximumCapacities.records.images)
            frames = try .init(reading: directory, layout: .frames, maximumCapacity: maximumCapacities.records.frames)
            nodes = try .init(reading: directory, layout: .nodes, maximumCapacity: maximumCapacities.records.nodes)
            strings = try .init(reading: directory, layout: .strings, maximumCapacity: maximumCapacities.stringBytes)
        }

        static func readMetadata(in directory: URL, id: SentryHangPersistence.ID) throws -> SentryMappedBytes {
            let metadata = try SentryMappedBytes(
                reading: directory.appendingPathComponent(Metadata.name),
                minimumByteCount: Metadata.byteCount,
                maximumByteCount: Metadata.byteCount
            )
            guard metadata.counter(at: Metadata.Offset.version) == Metadata.version else {
                throw SentryHangMappedStorageError.unsupportedVersion
            }
            guard metadata.uuid(at: Metadata.Offset.collectionID) == id.rawValue,
                  Double(bitPattern: metadata.word(at: Metadata.Offset.createdAt)).isFinite else {
                throw SentryHangMappedStorageError.invalidLayout
            }
            return metadata
        }
    }

    private let files: Files
    let episode: SentryMappedHangEpisode?

    var recordCapacities: SentryHangPersistence.RecordCapacities { files.recordCapacities }

    init(id: SentryHangPersistence.ID, createdAt: Date, capacities: SentryHangPersistence.Capacities,
         store: SentryHangCollectionStore, tracksEpisode: Bool = false) throws {
        // If creation fails because the directory already exists, it is not ours to clean up.
        let directory = try store.createDirectory(for: id)
        do {
            self.files = try Files(creating: directory, id: id, createdAt: createdAt, capacities: capacities)
            episode = tracksEpisode ? try SentryMappedHangEpisode(creating: directory) : nil
        } catch {
            store.removeDirectory(for: id)
            SentrySDKLog.error("Failed to initialize mapped hang collection \(id): \(error.localizedDescription)")
            throw error
        }
    }

    func appendImage(_ image: SentryHangPersistence.Image) throws -> SentryHangPersistence.Image.ID {
        let index = try files.images.nextIndex()
        let stringStart = files.strings.count
        let pathLength = image.path.utf8.count
        guard pathLength <= files.strings.capacity - stringStart else { throw Records.WriteError.capacityExceeded }

        // Commit the complete path before publishing the image that references it.
        var path = image.path
        path.withUTF8 { [files] bytes in
            files.strings.file.storeBytes(UnsafeRawBufferPointer(bytes), at: files.strings.offset(at: stringStart))
        }
        files.strings.publishCount(stringStart + pathLength)

        let offset = files.images.offset(at: index)
        let file = files.images.file
        file.storeWord(UInt64(stringStart), at: offset + ImageRecord.Offset.pathOffset)
        file.storeWord(UInt64(pathLength), at: offset + ImageRecord.Offset.pathLength)
        file.storeWord(image.loadAddress, at: offset + ImageRecord.Offset.loadAddress)
        file.storeWord(image.size, at: offset + ImageRecord.Offset.size)
        var flags: UInt64 = 0
        if let preferredLoadAddress = image.preferredLoadAddress {
            file.storeWord(preferredLoadAddress, at: offset + ImageRecord.Offset.preferredLoadAddress)
            flags |= ImageRecord.hasPreferredLoadAddress
        }
        if let debugUUID = image.debugUUID {
            file.storeUUID(debugUUID, at: offset + ImageRecord.Offset.debugUUID)
            flags |= ImageRecord.hasDebugUUID
        }
        file.storeWord(flags, at: offset + ImageRecord.Offset.flags)
        files.images.publishCount(index + 1)
        return Records.Image.ID(rawValue: index)
    }

    func appendFrame(_ frame: SentryHangPersistence.Frame) throws -> SentryHangPersistence.Frame.ID {
        let index = try files.frames.nextIndex()
        let offset = files.frames.offset(at: index)
        files.frames.file.storeWord(frame.instructionAddress, at: offset + FrameRecord.Offset.address)
        let imageID = frame.imageID.map { UInt64($0.rawValue) } ?? FrameRecord.unknownImage
        files.frames.file.storeWord(imageID, at: offset + FrameRecord.Offset.imageID)
        files.frames.publishCount(index + 1)
        return Records.Frame.ID(rawValue: index)
    }

    func appendNode(_ identity: SentryHangPersistence.Node.Identity) throws -> SentryHangPersistence.Node.ID {
        let index = try files.nodes.nextIndex()
        let offset = files.nodes.offset(at: index)
        let file = files.nodes.file
        file.storeWord(UInt64(identity.frameID.rawValue), at: offset + NodeRecord.Offset.frameID)
        switch identity.parent {
        case .root(let threadID):
            file.storeWord(NodeRecord.root, at: offset + NodeRecord.Offset.parentKind)
            file.storeWord(threadID, at: offset + NodeRecord.Offset.parentID)
        case .node(let parentID):
            file.storeWord(NodeRecord.descendant, at: offset + NodeRecord.Offset.parentKind)
            file.storeWord(UInt64(parentID.rawValue), at: offset + NodeRecord.Offset.parentID)
        }
        file.publishCounter(0, at: offset + NodeRecord.Offset.sampleCount)
        files.nodes.publishCount(index + 1)
        return Records.Node.ID(rawValue: index)
    }

    func recordSample(endingAt terminalNodeID: SentryHangPersistence.Node.ID) throws {
        let offset = try files.nodes.committedOffset(at: terminalNodeID.rawValue) + NodeRecord.Offset.sampleCount
        let (nextCount, overflowed) = files.nodes.file.counter(at: offset).addingReportingOverflow(1)
        guard !overflowed else { throw Records.WriteError.capacityExceeded }
        // The caller serializes writes. The aligned release store publishes the whole count
        // without exposing a torn value or implying any order of writeback across the files.
        files.nodes.file.publishCounter(nextCount, at: offset)
    }
}
