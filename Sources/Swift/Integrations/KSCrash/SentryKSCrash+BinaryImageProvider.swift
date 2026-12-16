internal import _SentryPrivate
internal import KSCrashRecordingCore

extension SentryKSCrash {
    final class BinaryImageSource: SentryBinaryImageSource {
        private struct EntryKey: Hashable {
            let loadAddress: UInt64
            let filePathAddress: UInt64
            let modDate: UInt64

            init(loadAddress: UInt64, filePathAddress: UInt64, modDate: UInt64) {
                self.loadAddress = loadAddress
                self.filePathAddress = filePathAddress
                self.modDate = modDate
            }

            init?(image: ks_dyld_image_info) {
                guard let header = image.imageLoadAddress else { return nil }
                self.loadAddress = UInt64(UInt(bitPattern: header))
                self.filePathAddress = UInt64(UInt(bitPattern: image.imageFilePath))
                self.modDate = UInt64(image.imageFileModDate)
            }
        }

        // Cached image records and the dyld entry list from the last complete scan,
        // used to skip re-extracting unchanged images. Accessed only under acquisitionMutex.
        private var entryCache: [EntryKey: SentryBinaryImageRecord] = [:]
        private var lastCompleteKeys: [EntryKey] = []
        private var lastCompleteDyldKey: EntryKey?
        private let beforeExtract: ((UInt64) -> Void)?

        init(beforeExtract: ((UInt64) -> Void)? = nil) {
            self.beforeExtract = beforeExtract
        }

        func start() {
            // Sentry clients need binary images even when the crash integration is disabled.
            // KSCrash installation calls this again safely when the integration is enabled.
            ksdl_init()
        }

        func stop() {
            // KSCrash owns its process-lifetime cache. Stop only clears our SDK-side entry cache.
            entryCache.removeAll(keepingCapacity: false)
            lastCompleteKeys.removeAll(keepingCapacity: false)
            lastCompleteDyldKey = nil
        }

        func currentRevision() -> SentryBinaryImageRevision? {
            var revision = SentryDyldImageListRevision()
            guard sentry_dyldImageListRevision(&revision) else {
                return nil
            }
            return SentryBinaryImageRevision(
                changeTimestamp: revision.changeTimestamp,
                infoArrayAddress: revision.infoArrayAddress,
                imageCount: revision.imageCount
            )
        }

        func acquireImages() -> SentryBinaryImageAcquisition {
            let revBefore = currentRevision()

            guard let copiedImages = copyImages() else {
                return SentryBinaryImageAcquisition(status: .unavailable, revision: nil, records: [])
            }

            let dyldHeader = ksbic_getDyldHeader()
            let dyldPath = ksbic_getDyldPath()
            let currentDyldKey: EntryKey? = dyldHeader.map {
                EntryKey(
                    loadAddress: UInt64(UInt(bitPattern: $0)),
                    filePathAddress: UInt64(UInt(bitPattern: dyldPath)),
                    modDate: 0
                )
            }

            // Fast path for addition-only loads: verify every previously observed raw entry is still
            // present at the same prefix index with the same (loadAddress, filePathAddress, modDate).
            if let delta = tryAcquireAppendOnlyDelta(
                copiedImages: copiedImages,
                currentDyldKey: currentDyldKey,
                revBefore: revBefore
            ) {
                return delta
            }

            let (records, nextEntryCache, nextKeys) = collectFullScan(
                copiedImages: copiedImages,
                dyldHeader: dyldHeader,
                dyldPath: dyldPath,
                dyldKey: currentDyldKey
            )
            entryCache = nextEntryCache

            return finalizeFullScan(
                records: records,
                nextKeys: nextKeys,
                dyldKey: currentDyldKey,
                revBefore: revBefore
            )
        }

        private func collectFullScan(
            copiedImages: [ks_dyld_image_info],
            dyldHeader: UnsafePointer<mach_header>?,
            dyldPath: UnsafePointer<CChar>,
            dyldKey: EntryKey?
        ) -> ([SentryBinaryImageRecord], [EntryKey: SentryBinaryImageRecord], [EntryKey]) {
            var records = [SentryBinaryImageRecord]()
            records.reserveCapacity(copiedImages.count + 1)
            var nextEntryCache = [EntryKey: SentryBinaryImageRecord](minimumCapacity: copiedImages.count + 1)
            var nextKeys = [EntryKey]()
            nextKeys.reserveCapacity(copiedImages.count)

            for image in copiedImages {
                guard let header = image.imageLoadAddress, let key = EntryKey(image: image) else {
                    continue
                }

                nextKeys.append(key)
                if let record = cachedOrExtracted(key: key, header: header, name: image.imageFilePath) {
                    nextEntryCache[key] = record
                    records.append(record)
                }
            }

            // dyld is intentionally absent from ksbic_getImages().
            if let dyldHeader, let dyldKey,
               let record = cachedOrExtracted(key: dyldKey, header: dyldHeader, name: dyldPath) {
                nextEntryCache[dyldKey] = record
                records.append(record)
            }

            return (records, nextEntryCache, nextKeys)
        }

        private func cachedOrExtracted(
            key: EntryKey,
            header: UnsafePointer<mach_header>,
            name: UnsafePointer<CChar>?
        ) -> SentryBinaryImageRecord? {
            if let cached = entryCache[key] {
                return cached
            }
            return extractRecord(header: header, name: name)
        }

        private func finalizeFullScan(
            records: [SentryBinaryImageRecord],
            nextKeys: [EntryKey],
            dyldKey: EntryKey?,
            revBefore: SentryBinaryImageRevision?
        ) -> SentryBinaryImageAcquisition {
            let revAfter = currentRevision()

            if let revBefore, let revAfter, revBefore == revAfter {
                lastCompleteKeys = nextKeys
                lastCompleteDyldKey = dyldKey
                return SentryBinaryImageAcquisition(status: .complete, revision: revAfter, records: records)
            }

            if revBefore == nil && revAfter == nil {
                lastCompleteKeys = nextKeys
                lastCompleteDyldKey = dyldKey
                return SentryBinaryImageAcquisition(status: .complete, revision: nil, records: records)
            }

            lastCompleteKeys.removeAll(keepingCapacity: true)
            lastCompleteDyldKey = nil

            return SentryBinaryImageAcquisition(status: .partial, revision: nil, records: records)
        }

        private func tryAcquireAppendOnlyDelta(
            copiedImages: [ks_dyld_image_info],
            currentDyldKey: EntryKey?,
            revBefore: SentryBinaryImageRevision?
        ) -> SentryBinaryImageAcquisition? {
            let prefixCount = lastCompleteKeys.count
            guard prefixCount > 0,
                  copiedImages.count >= prefixCount,
                  currentDyldKey == lastCompleteDyldKey
            else {
                return nil
            }

            for index in 0..<prefixCount {
                guard let key = EntryKey(image: copiedImages[index]), key == lastCompleteKeys[index] else {
                    return nil
                }
            }

            var addedRecords = [SentryBinaryImageRecord]()
            var appendedKeys = [EntryKey]()
            let tailCount = copiedImages.count - prefixCount
            if tailCount > 0 {
                addedRecords.reserveCapacity(tailCount)
                appendedKeys.reserveCapacity(tailCount)

                for index in prefixCount..<copiedImages.count {
                    let image = copiedImages[index]
                    guard let header = image.imageLoadAddress, let key = EntryKey(image: image) else {
                        continue
                    }

                    appendedKeys.append(key)
                    if let cached = entryCache[key] {
                        addedRecords.append(cached)
                    } else if let extracted = extractRecord(header: header, name: image.imageFilePath) {
                        entryCache[key] = extracted
                        addedRecords.append(extracted)
                    }
                }
            }

            let revAfter = currentRevision()
            if let revBefore, let revAfter, revBefore == revAfter {
                lastCompleteKeys.append(contentsOf: appendedKeys)
                return SentryBinaryImageAcquisition(status: .delta, revision: revAfter, records: addedRecords)
            }

            if revBefore == nil && revAfter == nil {
                lastCompleteKeys.append(contentsOf: appendedKeys)
                return SentryBinaryImageAcquisition(status: .delta, revision: nil, records: addedRecords)
            }

            lastCompleteKeys.removeAll(keepingCapacity: true)
            lastCompleteDyldKey = nil

            return SentryBinaryImageAcquisition(status: .partial, revision: nil, records: addedRecords)
        }

        /// Returns an owned copy of dyld's image-info array, or `nil` if unavailable or the safe copy failed.
        private func copyImages() -> [ks_dyld_image_info]? {
            var imageCount: UInt32 = 0
            guard let images = ksbic_getImages(&imageCount) else { return nil }
            if imageCount == 0 {
                return []
            }

            // Check before Int conversion/multiplication, which can otherwise trap on arm64_32.
            let stride = MemoryLayout<ks_dyld_image_info>.stride
            guard imageCount <= UInt32(Int32.max) / UInt32(stride) else { return nil }

            let count = Int(imageCount)
            let byteCount = count * stride
            var succeeded = false

            let copied = [ks_dyld_image_info](unsafeUninitializedCapacity: count) { buffer, initializedCount in
                // A successful copy owns the entries, not a globally stable loader snapshot.
                succeeded = ksmem_copySafely(images, buffer.baseAddress, Int32(byteCount))
                initializedCount = succeeded ? count : 0
            }

            return succeeded ? copied : nil
        }

        private func extractRecord(
            header: UnsafePointer<mach_header>,
            name: UnsafePointer<CChar>?
        ) -> SentryBinaryImageRecord? {
            beforeExtract?(UInt64(UInt(bitPattern: header)))
            // The image can be unloaded at any point from here on, so never dereference its header
            // or name directly: copy both through vm_read and skip the image if either is gone.
            guard let copiedName = copyName(name) else { return nil }

            var binaryImage = KSBinaryImage()
            var uuidBytes = [UInt8](repeating: 0, count: 16)
            return uuidBytes.withUnsafeMutableBufferPointer { uuid in
                guard let uuidStorage = uuid.baseAddress,
                      ksbic_copyTaskImage(mach_task_self_, UInt(bitPattern: header), &binaryImage, uuidStorage)
                else {
                    return nil
                }

                return copiedName.withUnsafeBufferPointer { nameBytes in
                    SentryBinaryImageRecord.from(
                        imageName: nameBytes.baseAddress,
                        vmAddress: binaryImage.vmAddress,
                        address: binaryImage.address,
                        size: binaryImage.size,
                        uuid: binaryImage.uuid
                    )
                }
            }
        }

        /// Returns a NUL-terminated copy of `name`, or nil if it is unreadable or longer than `maxNameLength`.
        private func copyName(_ name: UnsafePointer<CChar>?) -> [CChar]? {
            guard let name else { return nil }

            let maxNameLength = 4_096
            var buffer = [CChar](repeating: 0, count: maxNameLength)
            let copied = Int(buffer.withUnsafeMutableBytes {
                ksmem_copyMaxPossible(name, $0.baseAddress, Int32(maxNameLength))
            })

            guard let terminator = buffer[0..<copied].firstIndex(of: 0) else { return nil }

            return Array(buffer[...terminator])
        }
    }
}
