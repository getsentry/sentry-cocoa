internal import _SentryPrivate
import Foundation

/// Submits durable hang diagnostics without supplying a competing exception stack to Relay.
struct SentryAppHangReporter {
    private typealias FlameGraph = SentryRelayWireFormat.Attachments.FlameGraph
    let sink: SentryEventSourceSink
    let fileManager: SentryFileManager
    let currentRunId: SentryCurrentRun.ID
    var scopeStore: SentryScopePersistentStore?
    var maxBreadcrumbs: UInt = 100

    func capturePending(from store: SentryAppHangStore, beforeAccepting: () -> Bool) {
        guard sink.isAvailable, beforeAccepting() else { return }
        for record in store.pendingReports() {
            let diagnostic = store.readDiagnostic(for: record).flatMap { try? JSONEncoder().encode($0) }
            let session = abnormalSession(for: record, in: store)
            let result = submit(record, diagnostic: diagnostic, session: session, beforeAccepting: beforeAccepting)
            guard result == .accepted else { return }
            if session != nil { fileManager.deleteAbnormalSession() }
            store.complete(record)
        }
    }

    private func abnormalSession(for report: SentryAppHangReport, in store: SentryAppHangStore) -> SentrySession? {
        guard report.isFatal, let session = fileManager.readAbnormalSession(),
              session.abnormalMechanism == "anr_foreground" else { return nil }
        if let fatal = store.previousFatalHang {
            return fatal.episode.id == report.id ? session : nil
        }
        // A retry on a later launch only has the end time persisted by the session finalizer.
        // Compare at the precision of the serialized session.
        guard let timestamp = session.timestamp,
              sentry_toIso8601String(timestamp) == sentry_toIso8601String(report.observedAt) else { return nil }
        return session
    }

    func submit(_ record: SentryAppHangReport, diagnostic: Data?, session: SentrySession?,
                beforeAccepting: () -> Bool = { true }) -> SentryEventSourceSubmissionResult {
        let hint: Hint?
        if let diagnostic, hasAttributedStack(diagnostic) {
            let attachmentHint = Hint()
            attachmentHint.attachments = [FlameGraph.attachment(data: diagnostic)]
            hint = attachmentHint
        } else {
            SentrySDKLog.warning("Dropping a V3 hang event without a usable main-thread flamegraph.")
            guard session != nil else { return .accepted }
            hint = nil
        }
        return sink.submit(SentryEventSourceReport(source: .appHangV3, kind: .appHang(hint: hint, session: session),
                                                   runId: record.episode.runId, event: event(for: record)), beforeAccepting: beforeAccepting)
    }

    private func event(for record: SentryAppHangReport) -> Event {
        let fatal = record.isFatal
        let event = Event(level: fatal ? .fatal : .error)
        event.eventId = SentryId(uuid: record.id)
        event.timestamp = record.observedAt
        event.isFatalEvent = fatal
        event.context = ["app_hang": Self.hangContext(for: record)]
        applyPreviousRunData(to: event, runId: record.episode.runId)
        let exception = Exception(value: fatal ? "The app terminated while the main run loop was unresponsive." : "The main run loop was unresponsive and recovered.",
                                  type: fatal ? "FatalAppHang" : "NonFatalAppHang")
        let mechanism = Mechanism(type: "AppHangV3")
        mechanism.handled = NSNumber(value: !fatal)
        mechanism.synthetic = true
        exception.mechanism = mechanism
        event.exceptions = [exception]
        return event
    }

    // The client applies the live scope for this run. Previous scope and breadcrumbs rotate
    // at startup, so a report pending for more than one launch must not use them.
    private func applyPreviousRunData(to event: Event, runId: SentryCurrentRun.ID) {
        guard runId != currentRunId else { return }
        event.isFromPreviousProcess = true
        guard let previous = fileManager.readPreviousAppState(), previous.runId == runId else { return }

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

    private static func hangContext(for record: SentryAppHangReport) -> [String: Any] {
        let timing = record.episode
        let episode = timing.episode
        let dates: [String: Date?] = [
            "run_loop_iteration_started_at": episode.startedAt,
            "profiling_started_at": timing.profilingStartedAt,
            "profiling_ended_at": timing.profilingEndedAt,
            "foreground_observation_ended_at": episode.foregroundObservationEndedAt,
            "backgrounded_at": episode.backgroundedAt,
            "hang_recovery_observed_at": episode.recoveryObservedAt
        ]
        var context = dates.compactMapValues { $0?.timeIntervalSince1970 }
        context["duration"] = episode.duration.timeInterval
        return context
    }

    private func hasAttributedStack(_ data: Data) -> Bool {
        // Drop oversized attachments and payloads without a usable root for Relay culprit selection.
        guard data.count <= FlameGraph.maximumAttachmentBytes,
              let graph = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              graph["version"] as? String == "1", graph["platform"] as? String == "cocoa",
              let trees = graph["trees"] as? [[String: Any]],
              let nodes = graph["nodes"] as? [[String: Any]],
              let frames = graph["frames"] as? [[String: Any]] else { return false }
        return trees.contains { tree in
            guard tree["thread_attributed"] as? Bool == true, let roots = tree["roots"] as? [Int] else { return false }
            return roots.contains { root in
                guard nodes.indices.contains(root), let index = nodes[root]["frame_id"] as? Int,
                      frames.indices.contains(index), let address = frames[index]["instruction_addr"] as? String else { return false }
                return address.hasPrefix("0x") && UInt64(address.dropFirst(2), radix: 16) != nil
            }
        }
    }
}
