import Foundation

extension SentryMmapHangPersistence {
    /// Opens read-only mappings for recovery. The caller supplies upper bounds so a damaged
    /// collection cannot make recovery map arbitrary file sizes.
    /// A shared mapping is not a snapshot. Open it only after the writer has stopped or the
    /// originating process has ended.
    static func openReadView(id: SentryHangPersistence.ID, maximumCapacities: SentryHangPersistence.Capacities, store: SentryHangCollectionStore) throws -> ReadView {
        guard let directory = store.existingDirectory(for: id) else {
            throw SentryHangMappedStorageError.missingCollection
        }
        do {
            return try ReadView(directory: directory, id: id, maximumCapacities: maximumCapacities)
        } catch SentryMappedFile.MappingError.invalidSizeOrFileType {
            throw SentryHangMappedStorageError.invalidLayout
        }
    }

    struct ReadView {
        private typealias Records = SentryHangPersistence

        private let files: Files

        var createdAt: Date {
            Date(timeIntervalSince1970: Double(bitPattern: files.metadata.word(at: Metadata.Offset.createdAt)))
        }
        var imageCount: Int { files.images.count }
        var frameCount: Int { files.frames.count }
        var nodeCount: Int { files.nodes.count }

        fileprivate init(directory: URL, id: SentryHangPersistence.ID, maximumCapacities: SentryHangPersistence.Capacities) throws {
            files = try Files(reading: directory, id: id, maximumCapacities: maximumCapacities)
            for index in 0..<imageCount {
                _ = try pathRange(forImageAt: files.images.offset(at: index))
            }
        }

        func image(at index: Int) throws -> SentryHangPersistence.Image {
            let offset = try files.images.committedOffset(at: index)
            let range = try pathRange(forImageAt: offset)
            let path = files.strings.file.withBytes(at: files.strings.offset(at: range.lowerBound), count: range.count) {
                String(bytes: $0, encoding: .utf8)
            }
            let file = files.images.file
            let flags = file.word(at: offset + ImageRecord.Offset.flags)
            guard let path, flags & ~(ImageRecord.hasDebugUUID | ImageRecord.hasPreferredLoadAddress) == 0 else {
                throw SentryHangMappedStorageError.invalidLayout
            }
            return Records.Image(
                path: path,
                debugUUID: flags & ImageRecord.hasDebugUUID != 0 ? file.uuid(at: offset + ImageRecord.Offset.debugUUID) : nil,
                loadAddress: file.word(at: offset + ImageRecord.Offset.loadAddress),
                size: file.word(at: offset + ImageRecord.Offset.size),
                preferredLoadAddress: flags & ImageRecord.hasPreferredLoadAddress != 0 ? file.word(at: offset + ImageRecord.Offset.preferredLoadAddress) : nil
            )
        }

        func frame(at index: Int) throws -> SentryHangPersistence.Frame {
            let offset = try files.frames.committedOffset(at: index)
            let file = files.frames.file
            let rawImageID = file.word(at: offset + FrameRecord.Offset.imageID)
            let imageID = rawImageID == FrameRecord.unknownImage ? nil : try Records.Image.ID(rawValue: recordIndex(rawImageID))
            return Records.Frame(instructionAddress: file.word(at: offset + FrameRecord.Offset.address), imageID: imageID)
        }

        func node(at index: Int) throws -> SentryHangPersistence.Node {
            let offset = try files.nodes.committedOffset(at: index)
            let file = files.nodes.file
            let frameID = try Records.Frame.ID(rawValue: recordIndex(file.word(at: offset + NodeRecord.Offset.frameID)))
            let parentID = file.word(at: offset + NodeRecord.Offset.parentID)
            let parent: Records.Node.Parent
            switch file.word(at: offset + NodeRecord.Offset.parentKind) {
            case NodeRecord.root:
                parent = .root(threadID: parentID)
            case NodeRecord.descendant:
                parent = try .node(.init(rawValue: recordIndex(parentID)))
            default:
                throw SentryHangMappedStorageError.invalidLayout
            }
            return Records.Node(identity: .init(parent: parent, frameID: frameID), exclusiveSampleCount: file.counter(at: offset + NodeRecord.Offset.sampleCount))
        }

        private func pathRange(forImageAt offset: Int) throws -> Range<Int> {
            let file = files.images.file
            let stringCount = files.strings.count
            guard let start = Int(exactly: file.word(at: offset + ImageRecord.Offset.pathOffset)), start <= stringCount,
                  let length = Int(exactly: file.word(at: offset + ImageRecord.Offset.pathLength)), length <= stringCount - start else {
                throw SentryHangMappedStorageError.invalidLayout
            }
            return start..<(start + length)
        }

        private func recordIndex(_ value: UInt64) throws -> Int {
            guard let index = Int(exactly: value) else { throw SentryHangMappedStorageError.invalidLayout }
            return index
        }
    }
}
