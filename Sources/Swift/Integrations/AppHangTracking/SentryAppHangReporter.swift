internal import _SentryPrivate
import Foundation

/// Submits durable hang diagnostics without supplying a competing exception stack to Relay.
struct SentryAppHangReporter {
    private typealias FlameGraph = SentryRelayWireFormat.Attachments.FlameGraph
    let sink: SentryEventSourceSink
    let beforeSend: ((Event, Hint) -> Event?)?

    func capturePending(from store: SentryAppHangStore, liveDiagnostic: (id: UUID, graph: SentryAppHangFlameGraph.Payload)? = nil, beforeAccepting: () -> Bool) {
        guard sink.isAvailable, beforeAccepting() else { return }
        for record in store.pendingReports() {
            let diagnostic: Data?
            if let liveDiagnostic, liveDiagnostic.id == record.id {
                diagnostic = try? JSONEncoder().encode(liveDiagnostic.graph)
            } else {
                diagnostic = store.readDiagnostic(for: record)
            }
            let result = submit(record, diagnostic: diagnostic, session: store.readSession(for: record), beforeAccepting: beforeAccepting)
            guard result == .accepted else { return }
            store.complete(record)
        }
    }

    func submit(_ record: SentryAppHangRecord, diagnostic: Data?, session: SentrySession?,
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
        return sink.submit(SentryEventSourceReport(source: .appHangV3, kind: .appHang(hint: hint, session: session, beforeSend: beforeSend),
                                                   runId: record.runId, event: event(for: record)), beforeAccepting: beforeAccepting)
    }

    private func event(for record: SentryAppHangRecord) -> Event {
        let fatal = record.state == .fatal
        let event = Event(level: fatal ? .fatal : .error)
        event.eventId = SentryId(uuid: record.id)
        event.timestamp = record.updatedAt
        event.isFatalEvent = fatal
        // The serialized scope belongs to the episode, even if recovery occurred in this process.
        event.isFromPreviousProcess = true
        event.releaseName = record.context.release
        event.dist = record.context.dist
        event.environment = record.context.environment
        if let data = record.context.scope, let scope = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            event.tags = scope["tags"] as? [String: String]
            event.extra = scope["extra"] as? [String: Any]
            var context = scope["context"] as? [String: [String: Any]] ?? [:]
            if let trace = scope["traceContext"] as? [String: Any] {
                context["trace"] = trace
            }
            if let replayId = scope["replay_id"] as? String {
                context["replay"] = ["replay_id": replayId]
            }
            event.context = context
            event.fingerprint = scope["fingerprint"] as? [String]
            event.environment = scope["environment"] as? String ?? event.environment
            event.dist = scope["dist"] as? String ?? event.dist
            event.serializedBreadcrumbs = scope["breadcrumbs"] as? [[String: Any]]
            if let user = scope["user"] as? [String: Any] {
                event.user = DefaultUserDeserializer().user(from: user)
            }
        }
        var contexts = event.context ?? [:]
        contexts["app_hang"] = Self.hangContext(for: record)
        event.context = contexts
        let exception = Exception(value: fatal ? "The app terminated while the main run loop was unresponsive." : "The main run loop was unresponsive and recovered.",
                                  type: fatal ? "Fatal App Hang" : "App Hang")
        let mechanism = Mechanism(type: "AppHangV3")
        mechanism.handled = NSNumber(value: !fatal)
        mechanism.synthetic = true
        mechanism.data = ["app_hang_duration": record.duration]
        exception.mechanism = mechanism
        event.exceptions = [exception]
        return event
    }

    private static func hangContext(for record: SentryAppHangRecord) -> [String: Any] {
        let timing = record.timing
        let dates: [String: Date?] = [
            "run_loop_iteration_started_at": record.startedAt,
            "profiling_started_at": timing.profilingStartedAt,
            "profiling_ended_at": timing.profilingEndedAt,
            "foreground_observation_ended_at": timing.foregroundObservationEndedAt,
            "backgrounded_at": timing.backgroundedAt,
            "hang_recovery_observed_at": timing.recoveryObservedAt
        ]
        return dates.compactMapValues { $0?.timeIntervalSince1970 }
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
