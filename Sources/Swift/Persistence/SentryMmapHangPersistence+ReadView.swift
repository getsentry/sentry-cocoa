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
        private let files: Files

        var createdAt: Date { files.metadata.createdAt }
        var sdkVersion: String { files.metadata.sdkVersion }
        var imageCount: Int { files.images.count }
        var frameCount: Int { files.frames.count }
        var nodeCount: Int { files.nodes.count }

        fileprivate init(directory: URL, id: SentryHangPersistence.ID, maximumCapacities: SentryHangPersistence.Capacities) throws {
            files = try Files(reading: directory, id: id, maximumCapacities: maximumCapacities)
            // Image paths are appended in order. A committed string tail is valid if the writer
            // stopped after publishing a path but before publishing its image.
            var pathEnd = 0
            let stringCount = files.strings.count
            for index in 0..<imageCount {
                let offset = files.images.offset(atValidatedIndex: index)
                let range = try Image.Reader().pathRange(from: files.images.file, at: offset, committedStringBytes: stringCount)
                guard range.lowerBound == pathEnd else { throw SentryHangMappedStorageError.invalidLayout }
                pathEnd = range.upperBound
            }
        }

        func episode() throws -> SentryHangPersistence.Episode? {
            try Episode.Reader().read(from: files.episode)
        }

        func image(at index: Int) throws -> SentryHangPersistence.Image {
            let offset = try files.images.committedOffset(at: index)
            return try Image.Reader().read(from: files.images.file, at: offset, strings: files.strings)
        }

        func frame(at index: Int) throws -> SentryHangPersistence.Frame {
            let offset = try files.frames.committedOffset(at: index)
            let frame = try Frame.Reader().read(from: files.frames.file, at: offset)
            if let imageID = frame.imageID, imageID.rawValue >= imageCount {
                throw SentryHangMappedStorageError.invalidLayout
            }
            return frame
        }

        func node(at index: Int) throws -> SentryHangPersistence.Node {
            let offset = try files.nodes.committedOffset(at: index)
            let node = try Node.Reader().read(from: files.nodes.file, at: offset)
            guard node.identity.frameID.rawValue < frameCount else { throw SentryHangMappedStorageError.invalidLayout }
            if case .node(let parent) = node.identity.parent, parent.rawValue >= index {
                throw SentryHangMappedStorageError.invalidLayout
            }
            return node
        }
    }
}
