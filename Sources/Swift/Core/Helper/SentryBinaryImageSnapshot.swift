// swiftlint:disable missing_docs
import Foundation

/// Immutable internal value representing a loaded binary image.
/// Used as the cache's source of truth for reconciliation, lookup, and Swift consumers,
/// insulated from mutations to outward `SentryBinaryImageInfo` SPI views.
struct SentryBinaryImageRecord: Equatable {
    let name: String
    let uuid: String?
    let vmAddress: UInt64
    let address: UInt64
    let size: UInt64

    init(name: String, uuid: String?, vmAddress: UInt64, address: UInt64, size: UInt64) {
        self.name = name
        self.uuid = uuid
        self.vmAddress = vmAddress
        self.address = address
        self.size = size
    }

    init(info: SentryBinaryImageInfo) {
        self.name = info.name
        self.uuid = info.uuid
        self.vmAddress = info.vmAddress
        self.address = info.address
        self.size = info.size
    }

    static func from(
        imageName: UnsafePointer<CChar>?,
        vmAddress: UInt64,
        address: UInt64,
        size: UInt64,
        uuid: UnsafePointer<UInt8>?
    ) -> SentryBinaryImageRecord? {
        guard let imageName else {
            SentrySDKLog.warning("The image name was NULL. Can't add image to cache.")
            return nil
        }
        guard let name = String(cString: imageName, encoding: .utf8) else {
            SentrySDKLog.warning("Couldn't convert the binary image name to UTF-8.")
            return nil
        }

        return SentryBinaryImageRecord(
            name: name,
            uuid: uuid.map(Self.convertUUID),
            vmAddress: vmAddress,
            address: address,
            size: size
        )
    }

    private static func convertUUID(_ value: UnsafePointer<UInt8>) -> String {
        UUID(uuid: (
            value[0], value[1], value[2], value[3],
            value[4], value[5], value[6], value[7],
            value[8], value[9], value[10], value[11],
            value[12], value[13], value[14], value[15]
        )).uuidString
    }
}

/// Opaque revision token representing the observed state of dyld's image list.
struct SentryBinaryImageRevision: Equatable, ExpressibleByIntegerLiteral {
    let changeTimestamp: UInt64
    let infoArrayAddress: UInt64
    let imageCount: UInt32

    init(changeTimestamp: UInt64, infoArrayAddress: UInt64 = 0, imageCount: UInt32 = 0) {
        self.changeTimestamp = changeTimestamp
        self.infoArrayAddress = infoArrayAddress
        self.imageCount = imageCount
    }

    init(integerLiteral value: UInt64) {
        self.init(changeTimestamp: value)
    }
}

/// Result of one scan of the process's loaded binary images, including whether the scan
/// finished cleanly, saw only appended images, changed mid-scan, or failed.
struct SentryBinaryImageAcquisition {
    enum Status: Equatable {
        /// Bounded scan completed. Absent entries may be omitted from the snapshot.
        case complete
        /// Bounded scan completed and verified that all previously observed raw entries remain
        /// intact. `records` contains only the newly appended entries to merge into the snapshot.
        case delta
        /// Trustworthy records were obtained, but coverage may be incomplete (e.g. loader changed mid-scan).
        /// Absence does not necessarily mean an unload happened here, so leave the revision unacknowledged.
        case partial
        /// Overall acquisition failed. Let's keep the last usable snapshot.
        case unavailable
    }

    let status: Status
    let revision: SentryBinaryImageRevision?
    let records: [SentryBinaryImageRecord]
}

/// Supplies revision checks and safe reads of the process's loaded binary images.
protocol SentryBinaryImageSource: AnyObject {
    func start()
    func stop()
    /// Returns dyld's current image-list revision token (atomic acquire load), or `nil` if unavailable.
    func currentRevision() -> SentryBinaryImageRevision?
    /// Copies the loader's current image list, reads each image's metadata without dereferencing
    /// unmapped memory, and returns the scan outcome alongside the extracted records.
    func acquireImages() -> SentryBinaryImageAcquisition
}

/// Immutable, address-sorted snapshot of loaded binary images stored as two parallel arrays:
/// - `records`: immutable values used for binary search, reconciliation, and Swift consumers, insulated from caller mutations.
/// - `views`: prebuilt `SentryBinaryImageInfo` objects so `cache` and `getAllBinaryImages()` return in O(1) and reuse unchanged instances across refreshes.
struct SentryBinaryImageSnapshot {
    let records: [SentryBinaryImageRecord]
    let views: [SentryBinaryImageInfo]

    static let empty = SentryBinaryImageSnapshot(records: [], views: [])

    func indexOfImage(containing address: UInt64) -> Int? {
        let index = lowerBound(for: address)
        let candidate = (index < records.count && records[index].address == address) ? index : index - 1
        guard candidate >= 0 else { return nil }

        let record = records[candidate]
        guard record.size > 0, address >= record.address, (address - record.address) < record.size else {
            return nil
        }

        return candidate
    }

    func indexOfImage(startingAt address: UInt64) -> Int? {
        let index = lowerBound(for: address)
        guard index < records.count, records[index].address == address else { return nil }
        return index
    }

    func inserting(record: SentryBinaryImageRecord, view: SentryBinaryImageInfo) -> SentryBinaryImageSnapshot? {
        let index = lowerBound(for: record.address)
        guard index == records.count || records[index].address != record.address else {
            return nil
        }

        var nextRecords = records
        var nextViews = views
        nextRecords.insert(record, at: index)
        nextViews.insert(view, at: index)

        return SentryBinaryImageSnapshot(records: nextRecords, views: nextViews)
    }

    /// Returns the first index whose image address is `>= address`, or `records.count`.
    private func lowerBound(for address: UInt64) -> Int {
        var left = 0
        var right = records.count
        while left < right {
            let mid = left + (right - left) / 2
            if records[mid].address < address {
                left = mid + 1
            } else {
                right = mid
            }
        }
        return left
    }

    func removing(at address: UInt64) -> SentryBinaryImageSnapshot? {
        guard let index = indexOfImage(startingAt: address) else { return nil }

        var nextRecords = records
        var nextViews = views
        nextRecords.remove(at: index)
        nextViews.remove(at: index)

        return SentryBinaryImageSnapshot(records: nextRecords, views: nextViews)
    }

    /// Full reconciliation for a completed scan: reuses unchanged views, creates views for
    /// new/replacement records, and omits absent records.
    static func reconcileComplete(
        previous: SentryBinaryImageSnapshot,
        acquired: [SentryBinaryImageRecord]
    ) -> (SentryBinaryImageSnapshot, [SentryBinaryImageRecord]) {
        let sortedNew = normalizeSorted(acquired)
        var builder = Builder(capacity: sortedNew.count)
        let oldRecords = previous.records
        let oldViews = previous.views
        var oldIdx = 0

        for newRec in sortedNew {
            while oldIdx < oldRecords.count && oldRecords[oldIdx].address < newRec.address {
                oldIdx += 1
            }
            if oldIdx < oldRecords.count && oldRecords[oldIdx].address == newRec.address {
                builder.appendReconciled(old: oldRecords[oldIdx], oldView: oldViews[oldIdx], new: newRec)
                oldIdx += 1
            } else {
                builder.appendNew(newRec)
            }
        }

        return builder.build()
    }

    /// Merges a small set of newly appended records into an existing sorted snapshot.
    static func reconcileDelta(
        previous: SentryBinaryImageSnapshot,
        added: [SentryBinaryImageRecord]
    ) -> (SentryBinaryImageSnapshot, [SentryBinaryImageRecord]) {
        guard !added.isEmpty else {
            return (previous, [])
        }

        if added.count == 1 {
            let record = added[0]
            let view = SentryBinaryImageInfo(record: record)
            if let next = previous.inserting(record: record, view: view) {
                return (next, [record])
            }
        }

        return reconcilePartial(previous: previous, acquired: added)
    }

    /// Partial reconciliation: merges trustworthy acquired records into the previous snapshot
    /// without erasing previous entries that were not observed in the partial scan.
    static func reconcilePartial(
        previous: SentryBinaryImageSnapshot,
        acquired: [SentryBinaryImageRecord]
    ) -> (SentryBinaryImageSnapshot, [SentryBinaryImageRecord]) {
        let sortedNew = normalizeSorted(acquired)
        guard !sortedNew.isEmpty else {
            return (previous, [])
        }

        let oldRecords = previous.records
        let oldViews = previous.views
        var builder = Builder(capacity: max(oldRecords.count, sortedNew.count))
        var oldIdx = 0
        var newIdx = 0

        while oldIdx < oldRecords.count && newIdx < sortedNew.count {
            let oldRec = oldRecords[oldIdx]
            let newRec = sortedNew[newIdx]
            if oldRec.address < newRec.address {
                builder.appendExisting(oldRec, view: oldViews[oldIdx])
                oldIdx += 1
            } else if newRec.address < oldRec.address {
                builder.appendNew(newRec)
                newIdx += 1
            } else {
                builder.appendReconciled(old: oldRec, oldView: oldViews[oldIdx], new: newRec)
                oldIdx += 1
                newIdx += 1
            }
        }

        while oldIdx < oldRecords.count {
            builder.appendExisting(oldRecords[oldIdx], view: oldViews[oldIdx])
            oldIdx += 1
        }
        while newIdx < sortedNew.count {
            builder.appendNew(sortedNew[newIdx])
            newIdx += 1
        }

        return builder.build()
    }

    /// Sorts acquired records by address, deduplicating identical addresses (keeping the latest).
    private static func normalizeSorted(_ records: [SentryBinaryImageRecord]) -> [SentryBinaryImageRecord] {
        guard !records.isEmpty else { return [] }

        let sorted = records.sorted { $0.address < $1.address }
        var normalized = [SentryBinaryImageRecord]()
        normalized.reserveCapacity(sorted.count)

        for record in sorted {
            if let last = normalized.last, last.address == record.address {
                normalized[normalized.count - 1] = record
            } else {
                normalized.append(record)
            }
        }

        return normalized
    }

    /// Builds the two aligned snapshot arrays in lockstep while tracking newly added or replaced records.
    private struct Builder {
        private var records = [SentryBinaryImageRecord]()
        private var views = [SentryBinaryImageInfo]()
        private var added = [SentryBinaryImageRecord]()

        init(capacity: Int) {
            records.reserveCapacity(capacity)
            views.reserveCapacity(capacity)
        }

        mutating func appendExisting(_ record: SentryBinaryImageRecord, view: SentryBinaryImageInfo) {
            records.append(record)
            views.append(view)
        }

        mutating func appendNew(_ record: SentryBinaryImageRecord) {
            records.append(record)
            views.append(SentryBinaryImageInfo(record: record))
            added.append(record)
        }

        mutating func appendReconciled(
            old: SentryBinaryImageRecord,
            oldView: SentryBinaryImageInfo,
            new: SentryBinaryImageRecord
        ) {
            if old == new {
                appendExisting(new, view: oldView)
            } else {
                appendNew(new)
            }
        }

        func build() -> (SentryBinaryImageSnapshot, [SentryBinaryImageRecord]) {
            (SentryBinaryImageSnapshot(records: records, views: views), added)
        }
    }
}
// swiftlint:enable missing_docs
