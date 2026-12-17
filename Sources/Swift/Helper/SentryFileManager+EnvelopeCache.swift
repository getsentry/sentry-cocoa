import Foundation

extension SentryFileManager {
    // HTTP sends one file at a time. An eviction may update that file after the request
    // has been built. Preserve the original init separately until that attempt finishes.
    struct PriorityRead {
        let path: String
        var migratedInit: SentryEnvelopeItem?
    }

    func allFilesContentInFolder(path: String) -> [SentryFileContents] {
        allFilesInFolder(path).compactMap { filePath in
            getFileContents(folderPath: path, filePath: filePath)
        }
    }

    func getFileContents(folderPath: String, filePath: String) -> SentryFileContents? {
        let finalPath = (folderPath as NSString).appendingPathComponent(filePath)
        guard let content = FileManager.default.contents(atPath: finalPath) else {
            return nil
        }
        return SentryFileContents(path: finalPath, contents: content)
    }

    /// A retry reads the migrated file. On terminal completion only the original init is
    /// still unsent. Never send the crash or its terminal session update a second time.
    func finishPriorityEnvelope(atPath path: String) {
        priorityRead.withLock { current in
            defer { current = nil }
            let url = URL(fileURLWithPath: path)
            do {
                if current?.path == path, let item = current?.migratedInit {
                    let envelope = SentryEnvelope(id: nil, singleItem: item)
                    guard let data = SentrySerializationSwift.data(with: envelope) else { return }
                    try data.write(to: url, options: .atomic)
                    // Keep the original sort key but don't make startup wait for a session-only update.
                    let ordinary = url.deletingPathExtension().deletingPathExtension().appendingPathExtension("json")
                    try FileManager.default.moveItem(at: url, to: ordinary)
                } else {
                    try FileManager.default.removeItem(at: url)
                }
            } catch {
                SentrySDKLog.error("Failed to finish sending cached crash: \(error)")
            }
        }
    }

    func handleEnvelopesLimit(maxEnvelopes: UInt) {
        let envelopeFilePaths = allFilesInFolder(envelopesPath)
        let numberOfEnvelopesToRemove = envelopeFilePaths.count - Int(maxEnvelopes)
        if numberOfEnvelopesToRemove <= 0 {
            return
        }

        for i in 0..<numberOfEnvelopesToRemove {
            let envelopeFilePath = (envelopesPath as NSString).appendingPathComponent(envelopeFilePaths[i])
            var envelopePathsCopy = Array(envelopeFilePaths)
            envelopePathsCopy.remove(at: i)

            let envelopeData = FileManager.default.contents(atPath: envelopeFilePath)
            let envelope = SentrySerializationSwift.envelope(with: envelopeData ?? Data())
            let didMigrateSessionInit: Bool
            if let envelope {
                let folder = envelopesPath
                didMigrateSessionInit = priorityRead.withLock { current in
                    SentryMigrateSessionInit.migrateSessionInit(envelope: envelope, envelopesDirPath: folder, envelopeFilePaths: envelopePathsCopy) { path, item in
                        if current?.path == path { current?.migratedInit = item }
                    }
                }
            } else {
                didMigrateSessionInit = false
            }

            for item in envelope?.items ?? [] {
                let rateLimitCategory = SentryDataCategory(itemType: item.header.type)
                // When migrating the session init, the envelope to delete still contains the session
                // migrated to another envelope. Therefore, the envelope item is not deleted but
                // migrated.

                if didMigrateSessionInit && rateLimitCategory == SentryDataCategory.session {
                    continue
                }

                envelopeDeletedCallback?(item, rateLimitCategory)
            }
            priorityRead.withLock { current in
                if current?.path == envelopeFilePath { current = nil }
            }
            removeFile(atPath: envelopeFilePath)
        }
        SentrySDKLog.debug("Removed \(numberOfEnvelopesToRemove) file(s) from <\((envelopesPath as NSString).lastPathComponent)>")
    }
}
