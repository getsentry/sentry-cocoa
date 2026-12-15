import Foundation

enum SentryHangPersistence {
    typealias ID = SentryIdentifier<SentryHangPersistence, UUID>
}

#if DEBUG // Test support.
protocol SentryHangCollectionStore {
    func createDirectory(for collectionID: SentryHangPersistence.ID) throws -> URL
    func existingDirectory(for collectionID: SentryHangPersistence.ID) -> URL?
    func listCollectionIDs() -> [SentryHangPersistence.ID]
    func removeDirectory(for collectionID: SentryHangPersistence.ID)
}

extension SentryDefaultHangCollectionStore: SentryHangCollectionStore { }

protocol SentryHangCollectionFileManager: SentryFileManagerProtocol {
    func storageDirectoryURL(named name: SentryStorageDirectoryName) -> URL
    func createDirectory(named name: SentryStorageDirectoryName) throws -> URL
    func createDirectory(atPath path: String, withIntermediateDirectories: Bool) throws
    func allFilesInFolder(_ path: String) -> [String]
}

extension SentryFileManager: SentryHangCollectionFileManager { }
#else
typealias SentryHangCollectionStore = SentryDefaultHangCollectionStore
typealias SentryHangCollectionFileManager = SentryFileManager
#endif

/// Filesystem boundary of the disk-backed hang persistence implementation.
/// A listed directory may contain an incomplete collection. The caller owns validation
/// and must not delete collections that are still in use.
struct SentryDefaultHangCollectionStore {
    private static let storageName = SentryStorageDirectoryName.hangs

    private let fileManager: SentryHangCollectionFileManager
    private let rootDirectoryURL: URL

    init(fileManager: SentryHangCollectionFileManager) {
        self.fileManager = fileManager

        // Only assign the storage directory URL so it is non-optional, lazily create it when needed
        self.rootDirectoryURL = fileManager.storageDirectoryURL(named: Self.storageName)
    }

    func createDirectory(for collectionID: SentryHangPersistence.ID) throws -> URL {
        do {
            let directoryURL = collectionDirectoryURL(for: collectionID)

            // Lazily create the directory for storing hangs
            _ = try fileManager.createDirectory(named: Self.storageName)

            // Reject duplicate collection IDs so existing data is never overwritten.
            try fileManager.createDirectory(atPath: directoryURL.path, withIntermediateDirectories: false)
            SentrySDKLog.debug("Created hang collection \(collectionID)")

            return directoryURL
        } catch {
            SentrySDKLog.error("Failed to create hang collection \(collectionID): \(error.localizedDescription)")
            throw error
        }
    }

    func existingDirectory(for collectionID: SentryHangPersistence.ID) -> URL? {
        let directoryURL = collectionDirectoryURL(for: collectionID)
        do {
            let resourceValues = try directoryURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard resourceValues.isDirectory == true, resourceValues.isSymbolicLink == false else {
                return nil
            }
            SentrySDKLog.debug("Located hang collection \(collectionID)")
            return directoryURL
        } catch {
            SentrySDKLog.warning("Failed to inspect hang collection \(collectionID): \(error.localizedDescription)")
            return nil
        }
    }

    func listCollectionIDs() -> [SentryHangPersistence.ID] {
        let collectionIDs: [SentryHangPersistence.ID] = fileManager.allFilesInFolder(rootDirectoryURL.path).compactMap { entryName in
            guard let rawID = UUID(uuidString: entryName), entryName == rawID.uuidString else {
                return nil
            }
            let collectionID = SentryHangPersistence.ID(rawValue: rawID)
            return existingDirectory(for: collectionID) == nil ? nil : collectionID
        }
        SentrySDKLog.debug("Found \(collectionIDs.count) hang collection(s)")
        return collectionIDs
    }

    func removeDirectory(for collectionID: SentryHangPersistence.ID) {
        SentrySDKLog.debug("Deleting hang collection \(collectionID)")
        fileManager.removeFile(atPath: collectionDirectoryURL(for: collectionID).path)
    }

    private func collectionDirectoryURL(for collectionID: SentryHangPersistence.ID) -> URL {
        rootDirectoryURL.appendingPathComponent(collectionID.rawValue.uuidString, isDirectory: true)
    }
}
