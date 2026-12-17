import Foundation

/// Durable episode evidence. A diagnostic is optional and cannot change the observed outcome.
struct SentryAppHangRecord: Codable {
    enum State: UInt64, Codable {
        case unresolved = 1
        case paused = 2
        case backgrounded = 3
        case recovered = 4
        case interrupted = 5
        case fatal = 6

        init(_ outcome: SentryAppHangEpisode.Outcome) {
            switch outcome {
            case .ongoing: self = .unresolved
            case .paused: self = .paused
            case .backgrounded: self = .backgrounded
            case .recovered: self = .recovered
            case .interrupted: self = .interrupted
            }
        }
    }

    struct Timing: Codable {
        var profilingStartedAt: Date?
        var profilingEndedAt: Date?
        var foregroundObservationEndedAt: Date?
        var backgroundedAt: Date?
        var recoveryObservedAt: Date?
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
    var timing: Timing

    init(id: UUID, runId: SentryCurrentRun.ID, startedAt: Date, updatedAt: Date, duration: TimeInterval, state: State, context: Context, timing: Timing) {
        self.id = id
        self.runId = runId
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.duration = duration
        self.state = state
        self.context = context
        self.timing = timing
    }

    init(episode: SentryAppHangEpisode, runId: SentryCurrentRun.ID, observedAt: Date, state: State, context: Context) {
        let duration = episode.duration.timeInterval
        self.init(id: episode.id, runId: runId, startedAt: observedAt.addingTimeInterval(-duration), updatedAt: observedAt,
                  duration: duration, state: state, context: context, timing: .init())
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
