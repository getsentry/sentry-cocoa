import Foundation

/// Durable episode evidence. A diagnostic is optional and cannot change the observed outcome.
struct SentryAppHangRecord: Codable {
    enum State: String, Codable {
        case unresolved
        case recovered
        case interrupted
        case fatal
    }

    struct Context: Codable {
        let release: String?
        let environment: String?
        let dist: String?
        let scope: Data?
        let crashHandlerEnabled: Bool
        var inAppIncludes: [String]?
    }

    let id: UUID
    let runId: SentryCurrentRun.ID
    let startedAt: Date
    let context: Context
    var updatedAt: Date
    var duration: TimeInterval
    var state: State

    init(episode: SentryAppHangEpisode, runId: SentryCurrentRun.ID, observedAt: Date, state: State, context: Context) {
        id = episode.id
        self.runId = runId
        let duration = episode.duration.timeInterval
        startedAt = observedAt.addingTimeInterval(-duration)
        self.context = context
        updatedAt = observedAt
        self.duration = duration
        self.state = state
    }

    func isFatal(previous: SentryAppState, current: SentryAppState) -> Bool {
        guard state == .unresolved, context.crashHandlerEnabled,
              previous.runId == runId, runId != current.runId,
              duration.isFinite, duration >= 0,
              updatedAt.timeIntervalSince1970.isFinite, startedAt >= previous.systemBootTimestamp, updatedAt >= startedAt else {
            return false
        }
        return previous.isActive && previous.hasExplicitSDKRunningState && previous.isSDKRunning && !previous.wasTerminated && !previous.isDebugging
            && previous.vendorId == current.vendorId && previous.osVersion == current.osVersion
            && previous.systemBootTimestamp == current.systemBootTimestamp
            && previous.systemBootTimestamp.timeIntervalSince1970 > 0
    }
}
