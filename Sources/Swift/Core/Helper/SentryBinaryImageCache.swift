// swiftlint:disable missing_docs
internal import _SentryPrivate
import Foundation

/// Mutable Objective-C / SPI outward view of a cached binary image.
/// Kept separate from `SentryBinaryImageRecord` because callers can mutate its properties
/// and Objective-C / hybrid SPI consumers require an `NSObject` reference type.
@objc(SentryBinaryImageInfo)
@_spi(Private) public final class SentryBinaryImageInfo: NSObject {
    @objc public var name: String
    public var uuid: String?
    public var vmAddress: UInt64
    @objc public var address: UInt64
    public var size: UInt64

    public init(name: String, uuid: String?, vmAddress: UInt64, address: UInt64, size: UInt64) {
        self.name = name
        self.uuid = uuid
        self.vmAddress = vmAddress
        self.address = address
        self.size = size
        super.init()
    }

    convenience init(record: SentryBinaryImageRecord) {
        self.init(
            name: record.name,
            uuid: record.uuid,
            vmAddress: record.vmAddress,
            address: record.address,
            size: record.size
        )
    }

    static func from(
        imageName: UnsafePointer<CChar>?,
        vmAddress: UInt64,
        address: UInt64,
        size: UInt64,
        uuid: UnsafePointer<UInt8>?
    ) -> SentryBinaryImageInfo? {
        guard let record = SentryBinaryImageRecord.from(
            imageName: imageName,
            vmAddress: vmAddress,
            address: address,
            size: size,
            uuid: uuid
        ) else {
            return nil
        }
        return SentryBinaryImageInfo(record: record)
    }
}

/**
 * Keeps an immutable, sorted snapshot of loaded binary images for fast frame symbolication
 * and debug-image lookup, refreshing lazily when dyld's image-list revision changes.
 */
@objc(SentryBinaryImageCache)
@_spi(Private) public final class SentryBinaryImageCache: NSObject {
    private struct State {
        var isStarted = false
        var isDebug = false
        var acknowledgedRevision: SentryBinaryImageRevision?
        var snapshot: SentryBinaryImageSnapshot = .empty
        var resolvedProcessURL: URL?
        var mainExecutableAddress: UInt64?
    }

    /// Last published views without triggering loader acquisition. Returns `nil` when stopped.
    public var cache: [SentryBinaryImageInfo]? {
        stateMutex.withLock { state in
            state.isStarted ? state.snapshot.views : nil
        }
    }

    // Lock order: acquisitionMutex -> stateMutex (never acquire acquisitionMutex while holding stateMutex).
    /// Protects published lifecycle state, acknowledged revision, and current snapshot. Fast-path only; no I/O or extraction.
    private let stateMutex = SentryMutex(State())
    /// Serializes start, stop, and slow-path source acquisition/reconciliation outside stateMutex.
    private let acquisitionMutex = SentryMutex(())
    private let source: SentryBinaryImageSource
    private let processInfoWrapper: SentryProcessInfoSource

    @objc public override convenience init() {
        self.init(processInfoWrapper: Dependencies.processInfoWrapper)
    }

    convenience init(processInfoWrapper: SentryProcessInfoSource) {
        self.init(source: SentryKSCrash.BinaryImageSource(), processInfoWrapper: processInfoWrapper)
    }

    init(source: SentryBinaryImageSource, processInfoWrapper: SentryProcessInfoSource) {
        self.source = source
        self.processInfoWrapper = processInfoWrapper
        super.init()
    }

    @objc public func start(_ isDebug: Bool) {
        let newlyAdded: [SentryBinaryImageRecord] = acquisitionMutex.withLock { _ in
            let processURL = processInfoWrapper.processPath.map {
                URL(fileURLWithPath: $0).resolvingSymlinksInPath()
            }

            let shouldStart = stateMutex.withLock { state -> Bool in
                guard !state.isStarted else {
                    SentrySDKLog.debug("SentryBinaryImageCache is already started. Skipping start.")
                    return false
                }
                state.isStarted = true
                state.isDebug = isDebug
                state.acknowledgedRevision = nil
                state.snapshot = .empty
                state.resolvedProcessURL = processURL
                state.mainExecutableAddress = nil
                return true
            }
            guard shouldStart else { return [] }

            source.start()

            return refreshUnderAcquisitionLock()
        }

        validateDuplicatedSDK(for: newlyAdded)
    }

    @objc public func stop() {
        acquisitionMutex.withLock { _ in
            let shouldStop = stateMutex.withLock { state -> Bool in
                guard state.isStarted else {
                    SentrySDKLog.debug("SentryBinaryImageCache is already stopped. Skipping stop.")
                    return false
                }
                state.isStarted = false
                state.isDebug = false
                state.acknowledgedRevision = nil
                state.snapshot = .empty
                state.resolvedProcessURL = nil
                state.mainExecutableAddress = nil
                return true
            }
            guard shouldStop else { return }

            source.stop()
        }
    }

    // Compatibility SPI kept for hybrid/test callers.
    public func binaryImageAdded(
        imageName: UnsafePointer<CChar>?,
        vmAddress: UInt64,
        address: UInt64,
        size: UInt64,
        uuid: UnsafePointer<UInt8>?
    ) {
        guard let image = SentryBinaryImageInfo.from(
            imageName: imageName,
            vmAddress: vmAddress,
            address: address,
            size: size,
            uuid: uuid
        ) else {
            return
        }
        binaryImageAdded(image)
    }

    func binaryImageAdded(_ image: SentryBinaryImageInfo) {
        let record = SentryBinaryImageRecord(info: image)
        let shouldValidate = stateMutex.withLock { state -> Bool in
            guard state.isStarted,
                  let nextSnapshot = state.snapshot.inserting(record: record, view: image)
            else {
                return false
            }

            state.snapshot = nextSnapshot
            if state.mainExecutableAddress == nil {
                state.mainExecutableAddress = Self.resolveMainExecutableAddress(
                    in: nextSnapshot.records,
                    executableURL: state.resolvedProcessURL
                )
            }

            return state.isDebug
        }

        if shouldValidate {
            validateDuplicatedSDK(for: [record])
        }
    }

    func binaryImageRemoved(_ imageAddress: UInt64) {
        binaryImageRemoved(at: imageAddress)
    }

    func binaryImageRemoved(at address: UInt64) {
        stateMutex.withLock { state in
            guard state.isStarted,
                  let nextSnapshot = state.snapshot.removing(at: address)
            else {
                return
            }
            state.snapshot = nextSnapshot
        }
    }

    @objc
    public func imageByAddress(_ address: UInt64) -> SentryBinaryImageInfo? {
        guard let snapshot = acquireCurrentSnapshot() else { return nil }
        guard let index = snapshot.indexOfImage(containing: address) else { return nil }
        return snapshot.views[index]
    }

    /// Identifies the current process's main executable for live frame mapping.
    /// Stored crash reports and MetricKit payloads require their own process-specific identity.
    @objc
    public func isMainExecutableImage(_ image: SentryBinaryImageInfo) -> Bool {
        stateMutex.withLock { $0.mainExecutableAddress == image.address }
    }

    func getAllBinaryImages() -> [SentryBinaryImageInfo] {
        acquireCurrentSnapshot()?.views ?? []
    }

    /// Returns all immutable image records from a single acquired snapshot.
    func allImageRecords() -> [SentryBinaryImageRecord] {
        acquireCurrentSnapshot()?.records ?? []
    }

    /// Resolves a sequence of addresses against a single acquired snapshot, preserving input order and duplicates.
    func imageRecords<S: Sequence>(forAddresses addresses: S) -> [SentryBinaryImageRecord] where S.Element == UInt64 {
        guard let snapshot = acquireCurrentSnapshot() else { return [] }
        var result = [SentryBinaryImageRecord]()

        for address in addresses {
            if let index = snapshot.indexOfImage(containing: address) {
                result.append(snapshot.records[index])
            }
        }

        return result
    }

    /// Resolves a single address against a current snapshot as an immutable record.
    func imageRecord(byAddress address: UInt64) -> SentryBinaryImageRecord? {
        guard let snapshot = acquireCurrentSnapshot() else { return nil }
        guard let index = snapshot.indexOfImage(containing: address) else { return nil }
        return snapshot.records[index]
    }
}

private extension SentryBinaryImageCache {
    func acquireCurrentSnapshot() -> SentryBinaryImageSnapshot? {
        let currentRev = source.currentRevision()

        // Fast path: unchanged revision reuses the published snapshot without taking acquisitionMutex.
        let fastResult: (started: Bool, upToDate: Bool, snapshot: SentryBinaryImageSnapshot) = stateMutex.withLock { state in
            guard state.isStarted else {
                return (false, true, .empty)
            }
            if let currentRev, state.acknowledgedRevision == currentRev {
                return (true, true, state.snapshot)
            }
            return (true, false, state.snapshot)
        }

        if !fastResult.started {
            return nil
        }
        if fastResult.upToDate {
            return fastResult.snapshot
        }

        // Slow path: serialize acquisition outside stateMutex.
        let (snapshot, newlyAdded): (SentryBinaryImageSnapshot?, [SentryBinaryImageRecord]) = acquisitionMutex.withLock { _ in
            let recheckRev = source.currentRevision()
            let recheck: (started: Bool, upToDate: Bool, snapshot: SentryBinaryImageSnapshot) = stateMutex.withLock { state in
                guard state.isStarted else {
                    return (false, true, .empty)
                }
                if let recheckRev, state.acknowledgedRevision == recheckRev {
                    return (true, true, state.snapshot)
                }
                return (true, false, state.snapshot)
            }

            if !recheck.started {
                return (nil, [])
            }
            if recheck.upToDate {
                return (recheck.snapshot, [])
            }

            let added = refreshUnderAcquisitionLock()
            let published: SentryBinaryImageSnapshot? = stateMutex.withLock { state in
                state.isStarted ? state.snapshot : nil
            }
            return (published, added)
        }

        validateDuplicatedSDK(for: newlyAdded)
        return snapshot
    }

    /// Must be called while holding `acquisitionMutex` and NOT holding `stateMutex`.
    func refreshUnderAcquisitionLock() -> [SentryBinaryImageRecord] {
        let acquisition = source.acquireImages()

        let previous: (started: Bool, snapshot: SentryBinaryImageSnapshot) = stateMutex.withLock { state in
            (state.isStarted, state.snapshot)
        }
        guard previous.started else { return [] }

        let nextSnapshot: SentryBinaryImageSnapshot
        let added: [SentryBinaryImageRecord]
        let nextRevision: SentryBinaryImageRevision?

        switch acquisition.status {
        case .unavailable:
            // Overall acquisition failed: keep the last usable snapshot.
            return []
        case .complete:
            // Full scan completed: replace snapshot and omit absent images.
            (nextSnapshot, added) = SentryBinaryImageSnapshot.reconcileComplete(
                previous: previous.snapshot,
                acquired: acquisition.records
            )
            nextRevision = acquisition.revision
        case .delta:
            // Verified append-only prefix: merge only newly appended images.
            (nextSnapshot, added) = SentryBinaryImageSnapshot.reconcileDelta(
                previous: previous.snapshot,
                added: acquisition.records
            )
            nextRevision = acquisition.revision
        case .partial:
            // Incomplete/mid-scan change: merge without erasing unvisited images and keep revision unacknowledged.
            (nextSnapshot, added) = SentryBinaryImageSnapshot.reconcilePartial(
                previous: previous.snapshot,
                acquired: acquisition.records
            )
            nextRevision = nil
        }

        let isDebug = stateMutex.withLock { state -> Bool in
            guard state.isStarted else { return false }

            state.snapshot = nextSnapshot
            state.acknowledgedRevision = nextRevision
            if state.mainExecutableAddress == nil {
                state.mainExecutableAddress = Self.resolveMainExecutableAddress(
                    in: nextSnapshot.records,
                    executableURL: state.resolvedProcessURL
                )
            }

            return state.isDebug
        }

        return isDebug ? added : []
    }

    static func resolveMainExecutableAddress(
        in records: [SentryBinaryImageRecord],
        executableURL: URL?
    ) -> UInt64? {
        guard let executableURL else { return nil }
        return records.first {
            URL(fileURLWithPath: $0.name).resolvingSymlinksInPath() == executableURL
        }?.address
    }

    func validateDuplicatedSDK(for records: [SentryBinaryImageRecord]) {
        guard !records.isEmpty else { return }

        for record in records {
            LoadValidator.checkForDuplicatedSDK(
                imageName: record.name,
                imageAddress: NSNumber(value: record.address),
                imageSize: NSNumber(value: record.size),
                objcRuntimeWrapper: Dependencies.objcRuntimeWrapper,
                dispatchQueueWrapper: Dependencies.dispatchQueueWrapper
            )
        }
    }
}
// swiftlint:enable missing_docs
