internal import _SentryPrivate
internal import KSCrashRecordingCore
import Darwin
import MachO

extension SentryKSCrash {
    final class BinaryImageSource: SentryBinaryImageSource {
        struct ImageList {
            let images: [ks_dyld_image_info]
            let uuids: [dyld_uuid_info]?

            // dyld can reuse the load address, path pointer and modification date for a different
            // library. Its separate UUID list covers images outside the shared cache. Neither
            // list alone is sufficient. Identical UUIDs (including missing UUIDs represented by
            // zeros) cannot distinguish replacements that also reuse every raw image field.
            func extends(_ previous: ImageList) -> Bool {
                guard let uuids, let oldUUIDs = previous.uuids else { return false }
                return Self.hasPrefix(images, previous.images) && Self.hasPrefix(uuids, oldUUIDs)
            }

            // Compare only the copied bytes of these two C structs, never the pointers they contain.
            private static func hasPrefix<T: BitwiseCopyable>(_ entries: [T], _ prefix: [T]) -> Bool {
                guard entries.count >= prefix.count else { return false }

                return entries.withUnsafeBytes { bytes in
                    prefix.withUnsafeBytes { old in
                        guard let base = bytes.baseAddress, let oldBase = old.baseAddress else { return old.isEmpty }

                        return memcmp(base, oldBase, old.count) == 0
                    }
                }
            }
        }

        // Only accessed under acquisitionMutex. The cache's snapshot holds the extracted metadata.
        private var previousList: ImageList?
        private var sharedCache = SentryDyldSharedCache()
        private static let maxNameLength = 4_096
        private let beforeExtract: ((UInt64) -> Void)?

        init(beforeExtract: ((UInt64) -> Void)? = nil) {
            self.beforeExtract = beforeExtract
        }

        func start() {
            // Sentry clients need binary images even when the crash integration is disabled.
            // KSCrash installation calls this again safely when the integration is enabled.
            ksdl_init()
            sentry_initDyldSharedCache(&sharedCache)
        }

        func stop() {
            previousList = nil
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
            var imageCount: UInt32 = 0
            let imagePointer = ksbic_getImages(&imageCount)
            guard let images = copyEntries(imagePointer, count: UInt(imageCount)) else {
                return SentryBinaryImageAcquisition(status: .unavailable, revision: nil, records: [])
            }

            var uuidCount: UInt = 0
            let uuidPointer = sentry_dyldImageUUIDs(&uuidCount)
            let list = ImageList(images: images, uuids: copyEntries(uuidPointer, count: uuidCount))
            let prefixCount: Int
            if let previousList, list.extends(previousList) {
                prefixCount = previousList.images.count
            } else {
                prefixCount = 0
            }

            let isDelta = prefixCount > 0
            // dyld itself is not in ksbic_getImages() and stays loaded for the process lifetime.
            let dyldHeader = isDelta ? nil : ksbic_getDyldHeader()
            let expected = images.count - prefixCount + (dyldHeader == nil ? 0 : 1)
            var records = [SentryBinaryImageRecord]()
            records.reserveCapacity(expected)
            for image in images.dropFirst(prefixCount) {
                if let header = image.imageLoadAddress,
                   let record = extractRecord(header: header, name: image.imageFilePath) {
                    records.append(record)
                }
            }

            if let dyldHeader, let record = extractRecord(header: dyldHeader, name: ksbic_getDyldPath()) {
                records.append(record)
            }

            let revAfter = currentRevision()
            guard revBefore == revAfter else {
                previousList = nil
                return SentryBinaryImageAcquisition(status: .partial, revision: nil, records: records)
            }

            // Retry failed extractions on the next loader change, not on every lookup.
            previousList = records.count == expected ? list : nil

            return SentryBinaryImageAcquisition(status: isDelta ? .delta : .complete, revision: revAfter, records: records)
        }

        /// Copy dyld's image or UUID entries without dereferencing potentially unmapped loader memory.
        private func copyEntries<T: BitwiseCopyable>(_ pointer: UnsafePointer<T>?, count: UInt) -> [T]? {
            guard let pointer else { return nil }
            if count == 0 { return [] }

            // Check before Int conversion/multiplication, which can otherwise trap on arm64_32.
            let stride = MemoryLayout<T>.stride
            guard count <= UInt(Int32.max) / UInt(stride) else { return nil }

            let byteCount = Int32(Int(count) * stride)
            var succeeded = false
            let copied = [T](unsafeUninitializedCapacity: Int(count)) { buffer, initializedCount in
                succeeded = ksmem_copySafely(pointer, buffer.baseAddress, byteCount)
                initializedCount = succeeded ? Int(count) : 0
            }

            return succeeded ? copied : nil
        }

        private func extractRecord(
            header: UnsafePointer<mach_header>,
            name: UnsafePointer<CChar>?
        ) -> SentryBinaryImageRecord? {
            beforeExtract?(UInt64(UInt(bitPattern: header)))
            // A cached image's path need not be in the same mapping as its header. Verify each
            // independently and use safe VM copies for anything dyld could unload.
            if sentry_sharedCacheContainsName(&sharedCache, name, Self.maxNameLength) {
                return readMetadata(header: header, name: name)
            }
            guard let copiedName = copyName(name) else { return nil }
            return copiedName.withUnsafeBufferPointer { readMetadata(header: header, name: $0.baseAddress) }
        }

        private func readMetadata(
            header: UnsafePointer<mach_header>,
            name: UnsafePointer<CChar>?
        ) -> SentryBinaryImageRecord? {
            var image = SentryDyldSharedImage()
            if sentry_readSharedCacheImage(&sharedCache, header, &image) {
                return SentryBinaryImageRecord.from(
                    imageName: name,
                    vmAddress: image.vmAddress,
                    address: UInt64(UInt(bitPattern: header)),
                    size: image.size,
                    uuid: image.uuid
                )
            }

            var binaryImage = KSBinaryImage()
            var uuidBytes = [UInt8](repeating: 0, count: 16)

            return uuidBytes.withUnsafeMutableBufferPointer { uuid in
                guard let uuidStorage = uuid.baseAddress,
                      ksbic_copyTaskImage(mach_task_self_, UInt(bitPattern: header), &binaryImage, uuidStorage)
                else {
                    return nil
                }

                return SentryBinaryImageRecord.from(
                    imageName: name,
                    vmAddress: binaryImage.vmAddress,
                    address: binaryImage.address,
                    size: binaryImage.size,
                    uuid: binaryImage.uuid
                )
            }
        }

        /// Returns a NUL-terminated copy of `name`, or nil if it is unreadable or longer than `maxNameLength`.
        private func copyName(_ name: UnsafePointer<CChar>?) -> [CChar]? {
            guard let name else { return nil }

            var buffer = [CChar](repeating: 0, count: Self.maxNameLength)
            let copied = Int(buffer.withUnsafeMutableBytes {
                ksmem_copyMaxPossible(name, $0.baseAddress, Int32(Self.maxNameLength))
            })

            guard let terminator = buffer[0..<copied].firstIndex(of: 0) else { return nil }

            return Array(buffer[...terminator])
        }
    }
}
