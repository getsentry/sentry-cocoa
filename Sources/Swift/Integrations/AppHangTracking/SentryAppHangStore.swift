import Foundation

/// Stores one reportable episode and rotates the previous run's diagnostic before the new run writes.
/// The small metadata record can be classified at startup without loading the graph.
final class SentryAppHangStore {
    typealias Diagnostic = SentryRelayWireFormat.Attachments.FlameGraph

    enum DiagnosticFailure: Error {
        case encodingFailed
        case attachmentTooLarge
        case writeFailed
    }

    private struct State {
        var current: SentryAppHangRecord?
        var previousFatal: SentryAppHangRecord?
        var processedPreviousRun = false
    }

    private let fileManager: SentryFileManager
    private let runId: SentryCurrentRun.ID
    private let state = SentryMutex(State())
    let recordPath: String
    private let diagnosticPath: String
    private let previousDiagnosticPath: String

    init(fileManager: SentryFileManager, runId: SentryCurrentRun.ID) {
        self.fileManager = fileManager
        self.runId = runId
        let directory = fileManager.getSentryPathAsURL()
        recordPath = directory.appendingPathComponent("app-hang-v3.plist").path
        diagnosticPath = directory.appendingPathComponent("app-hang-v3.flamegraph").path
        previousDiagnosticPath = directory.appendingPathComponent("previous.app-hang-v3.flamegraph").path
    }

    /// Records recovery or interruption before handing the result off to any consumer.
    func record(_ episode: SentryAppHangEpisode, observedAt: Date, context: () -> SentryAppHangRecord.Context) -> SentryAppHangRecord? {
        guard episode.isReportingEligible else { return nil }
        // Scope serialization can acquire other locks. Never invoke it under the store mutex.
        let existingContext = state.withLock { $0.current?.id == episode.id ? $0.current?.context : nil }
        let episodeContext = existingContext ?? context()
        return state.withLock { state in
            let outcome: SentryAppHangRecord.State
            switch episode.outcome {
            case .ongoing: outcome = .unresolved
            case .recovered: outcome = .recovered
            case .interrupted: outcome = .interrupted
            }
            var record: SentryAppHangRecord
            if let current = state.current, current.id == episode.id {
                guard current.state == .unresolved else { return nil }
                record = current
                record.duration = max(current.duration, episode.duration.timeInterval)
                record.updatedAt = max(current.updatedAt, observedAt)
                record.state = outcome
            } else {
                // A late terminal callback from an older subscription cannot resolve a newer hang.
                guard outcome == .unresolved || state.current?.state != .unresolved else { return nil }
                fileManager.removeFile(atPath: diagnosticPath)
                record = SentryAppHangRecord(episode: episode, runId: runId, observedAt: observedAt, state: outcome, context: episodeContext)
            }
            guard write(record) else {
                if outcome != .unresolved {
                    state.current = nil
                    // If the terminal state can't be written, the old unresolved record is no longer evidence.
                    fileManager.removeFile(atPath: recordPath)
                }
                return nil
            }
            state.current = record
            return record
        }
    }

    /// Retry a failed initial record write with the original observation time, not the
    /// checkpoint time. The writer serializes this with recovery and subsequent episodes.
    func checkpoint(_ payload: Diagnostic, for episode: SentryAppHangEpisode, firstObservedAt: Date,
                    observedAt: Date, context: () -> SentryAppHangRecord.Context) -> Result<Void, DiagnosticFailure> {
        if !state.withLock({ $0.current?.id == episode.id }) {
            guard record(episode, observedAt: firstObservedAt, context: context) != nil else { return .failure(.writeFailed) }
        }
        return writeDiagnostic(payload, episodeID: episode.id, observedAt: observedAt)
    }

    func writeDiagnostic(_ payload: Diagnostic, episodeID: UUID, observedAt: Date? = nil) -> Result<Void, DiagnosticFailure> {
        guard let data = try? JSONEncoder().encode(payload) else { return .failure(.encodingFailed) }
        return writeDiagnostic(data, episodeID: episodeID, observedAt: observedAt)
    }

    @discardableResult
    func writeDiagnostic(_ data: Data, episodeID: UUID, observedAt: Date? = nil) -> Result<Void, DiagnosticFailure> {
        guard !data.isEmpty else { return .failure(.encodingFailed) }
        guard data.count <= Diagnostic.maximumAttachmentBytes else { return .failure(.attachmentTooLarge) }
        return state.withLock { state in
            guard var current = state.current, current.id == episodeID,
                  fileManager.write(data, toPath: diagnosticPath) else { return .failure(.writeFailed) }
            if let observedAt, current.state == .unresolved, observedAt > current.updatedAt {
                current.updatedAt = observedAt
                current.duration = max(current.duration, observedAt.timeIntervalSince(current.startedAt))
                guard write(current) else { return .failure(.writeFailed) }
                state.current = current
            }
            return .success(())
        }
    }

    private func write(_ record: SentryAppHangRecord) -> Bool {
        guard let data = try? PropertyListEncoder().encode(record) else { return false }
        return fileManager.write(data, toPath: recordPath)
    }

    var previousFatalHang: SentryAppHangRecord? {
        state.withLock { $0.previousFatal }
    }

    /// Only startup classifies and consumes evidence. A nil crash result means it was unavailable.
    @discardableResult
    func classifyPreviousRun(currentAppState: SentryAppState, crashedLastLaunch: Bool?) -> SentryAppHangRecord? {
        state.withLock { state in
            guard !state.processedPreviousRun else { return crashedLastLaunch == false ? state.previousFatal : nil }
            guard currentAppState.runId == runId else { return nil }
            state.processedPreviousRun = true
            let record = (try? fileManager.readData(fromPath: recordPath)).flatMap {
                try? PropertyListDecoder().decode(SentryAppHangRecord.self, from: $0)
            }
            guard record?.runId != runId else { return nil }
            fileManager.removeFile(atPath: recordPath)
            if let record, crashedLastLaunch == false, let previous = fileManager.readPreviousAppState(),
               record.isFatal(previous: previous, current: currentAppState) {
                fileManager.moveState(diagnosticPath, toPreviousState: previousDiagnosticPath)
                state.previousFatal = record
                SentrySDKLog.debug("Inferred a fatal V3 app hang from the previous run's unresolved episode.")
            } else {
                fileManager.removeFile(atPath: diagnosticPath)
                fileManager.removeFile(atPath: previousDiagnosticPath)
            }
            return state.previousFatal
        }
    }

    func readPreviousDiagnostic(for record: SentryAppHangRecord) -> Data? {
        guard state.withLock({ $0.previousFatal?.id == record.id }),
              let data = try? fileManager.readData(fromPath: previousDiagnosticPath),
              !data.isEmpty, data.count <= Diagnostic.maximumAttachmentBytes else { return nil }
        return data
    }
}
