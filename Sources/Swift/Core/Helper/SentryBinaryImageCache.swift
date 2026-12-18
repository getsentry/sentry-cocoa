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
            let shouldStart = stateMutex.withLock { state -> Bool in
                guard !state.isStarted else {
                    SentrySDKLog.debug("SentryBinaryImageCache is already started. Skipping start.")
                    return false
                }
                state = State(isStarted: true, isDebug: isDebug)
                return true
            }
            guard shouldStart else { return [] }

            source.start()
            return refreshUnderAcquisitionLock(previous: .empty, startupProcessPath: processInfoWrapper.processPath).added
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
                state = State()
                return true
            }
            guard shouldStop else { return }

            source.stop()
        }
    }

    @objc
    public func imageByAddress(_ address: UInt64) -> SentryBinaryImageInfo? {
        let snapshot = acquireCurrentSnapshot()
        guard let index = snapshot.indexOfImage(containing: address) else { return nil }
        return snapshot.views[index]
    }

    /// Identifies the current process's main executable for live frame mapping.
    /// Stored crash reports and MetricKit payloads require their own process-specific identity.
    @objc
    public func isMainExecutableImage(_ image: SentryBinaryImageInfo) -> Bool {
        stateMutex.withLock { $0.mainExecutableAddress == image.address }
    }

    /// Returns all immutable image records from a single acquired snapshot.
    func allImageRecords() -> [SentryBinaryImageRecord] {
        acquireCurrentSnapshot().records
    }

    /// Resolves a sequence of addresses against a single acquired snapshot, preserving input order and duplicates.
    func imageRecords<S: Sequence>(forAddresses addresses: S) -> [SentryBinaryImageRecord] where S.Element == UInt64 {
        let snapshot = acquireCurrentSnapshot()
        var result = [SentryBinaryImageRecord]()

        for address in addresses {
            if let index = snapshot.indexOfImage(containing: address) {
                result.append(snapshot.records[index])
            }
        }

        return result
    }
}

private extension SentryBinaryImageCache {
    func publishedSnapshot() -> (snapshot: SentryBinaryImageSnapshot, needsRefresh: Bool) {
        let revision = source.currentRevision()
        return stateMutex.withLock { state in
            // A stopped cache publishes an empty snapshot. An unavailable revision never counts as a hit.
            let needsRefresh = state.isStarted && (revision == nil || revision != state.acknowledgedRevision)
            return (state.snapshot, needsRefresh)
        }
    }

    func acquireCurrentSnapshot() -> SentryBinaryImageSnapshot {
        let current = publishedSnapshot()
        guard current.needsRefresh else { return current.snapshot }

        let (snapshot, added): (SentryBinaryImageSnapshot, [SentryBinaryImageRecord]) = acquisitionMutex.withLock { _ in
            // Another writer may have refreshed or stopped the cache while we waited.
            let latest = publishedSnapshot()
            guard latest.needsRefresh else { return (latest.snapshot, []) }
            return refreshUnderAcquisitionLock(previous: latest.snapshot)
        }

        validateDuplicatedSDK(for: added)
        return snapshot
    }

    /// All writers hold `acquisitionMutex`, so the lifecycle and previous snapshot stay stable until publication.
    func refreshUnderAcquisitionLock(
        previous: SentryBinaryImageSnapshot,
        startupProcessPath: String? = nil
    ) -> (snapshot: SentryBinaryImageSnapshot, added: [SentryBinaryImageRecord]) {
        let acquisition = source.acquireImages()

        let nextSnapshot: SentryBinaryImageSnapshot
        let added: [SentryBinaryImageRecord]
        let nextRevision: SentryBinaryImageRevision?

        switch acquisition.status {
        case .unavailable:
            return (previous, [])
        case .complete:
            // Full scan completed: replace snapshot and omit absent images.
            (nextSnapshot, added) = SentryBinaryImageSnapshot.reconcileComplete(
                previous: previous,
                acquired: acquisition.records
            )
            nextRevision = acquisition.revision
        case .delta:
            // Verified append-only prefix: merge only newly appended images.
            (nextSnapshot, added) = SentryBinaryImageSnapshot.reconcileDelta(
                previous: previous,
                added: acquisition.records
            )
            nextRevision = acquisition.revision
        case .partial:
            // Incomplete/mid-scan change: merge without erasing unvisited images and keep revision unacknowledged.
            (nextSnapshot, added) = SentryBinaryImageSnapshot.reconcilePartial(
                previous: previous,
                acquired: acquisition.records
            )
            nextRevision = nil
        }

        // Resolve once per cache lifetime, before publishing and without blocking readers on filesystem I/O.
        let mainExecutableAddress = startupProcessPath.flatMap { path in
            let executableURL = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            return nextSnapshot.records.first {
                URL(fileURLWithPath: $0.name).resolvingSymlinksInPath() == executableURL
            }?.address
        }

        let isDebug = stateMutex.withLock { state -> Bool in
            state.snapshot = nextSnapshot
            state.acknowledgedRevision = nextRevision
            if let mainExecutableAddress {
                state.mainExecutableAddress = mainExecutableAddress
            }

            return state.isDebug
        }

        return (nextSnapshot, isDebug ? added : [])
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
