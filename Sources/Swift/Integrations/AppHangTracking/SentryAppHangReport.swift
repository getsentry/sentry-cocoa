internal import _SentryPrivate
import Foundation

struct SentryAppHangReport {
    let episode: SentryHangPersistence.Episode
    let isFatal: Bool

    var id: UUID { episode.episode.id }
    var observedAt: Date { episode.episode.observedAt }

    /// The client applies the live scope for this run. The SDK's previous scope and breadcrumbs
    /// rotate at startup, so a report pending for more than one launch must not use them.
    func applyPreviousRunData(
        to event: Event,
        currentRunId: SentryCurrentRun.ID,
        fileManager: SentryFileManager,
        scopeStore: SentryScopePersistentStore?,
        maxBreadcrumbs: UInt
    ) {
        guard episode.runId != currentRunId else {
            return
        }
        event.isFromPreviousProcess = true
        guard let previous = fileManager.readPreviousAppState(), previous.runId == episode.runId else {
            return
        }

        event.releaseName = previous.releaseName
        event.user = scopeStore?.readPreviousUserFromDisk()
        event.dist = scopeStore?.readPreviousDistFromDisk()
        event.environment = scopeStore?.readPreviousEnvironmentFromDisk()
        event.tags = scopeStore?.readPreviousTagsFromDisk()
        event.extra = scopeStore?.readPreviousExtrasFromDisk()
        event.fingerprint = scopeStore?.readPreviousFingerprintFromDisk()
        if let context = scopeStore?.readPreviousContextFromDisk() {
            event.context = context.merging(event.context ?? [:]) { _, existing in existing }
        }
        event.breadcrumbs = []
        event.serializedBreadcrumbs = Array(fileManager.readPreviousBreadcrumbs().suffix(Int(clamping: maxBreadcrumbs)))
    }
}
