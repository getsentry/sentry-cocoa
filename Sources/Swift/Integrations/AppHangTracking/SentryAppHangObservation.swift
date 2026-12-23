import Foundation

/// Tracks active delays and the recovery of an episode that outlasts foreground observation.
struct SentryAppHangObservation {
    /// Eligibility is shared by the V3 observers and stays latched until the episode ends.
    struct Update {
        let episode: SentryAppHangEpisode
        let isSamplingEligible: Bool
        let isReportingEligible: Bool
    }

    private enum State {
        case idle
        case ongoing(Update?)
        case awaitingRecovery(Update)
        case inactive
    }

    private var state = State.idle
    private var isActive = true
    private var lastProgress: TimeInterval?
    private let profilingThreshold: SentryDuration
    private let reportingThreshold: SentryDuration

    var reportableEpisodeID: UUID? {
        switch state {
        case .ongoing(let update?), .awaitingRecovery(let update):
            return update.isReportingEligible ? update.episode.id : nil
        default:
            return nil
        }
    }

    init(profilingThreshold: SentryDuration, reportingThreshold: SentryDuration) {
        self.profilingThreshold = profilingThreshold
        self.reportingThreshold = reportingThreshold
    }

    /// Reports eligibility changes, recovery, and progress once per second while reportable.
    mutating func observe(_ delay: SentryRunLoopDelay) -> Update? {
        let previous: Update?
        switch state {
        case .inactive:
            return nil
        case .awaitingRecovery(let foreground):
            guard !delay.isOngoing else { return nil }
            state = isActive ? .idle : .inactive
            return endingObservation(of: foreground, with: .recovered, at: delay.observedAt)
        case .idle:
            // A new observer can join a shared subscription after a delay has already started.
            // Only report recovery for delays this observer saw while they were ongoing.
            guard delay.isOngoing else { return nil }
            previous = nil
        case .ongoing(let episode):
            previous = episode
        }

        let duration = SentryDuration.seconds(delay.duration)
        let isSamplingEligible = previous?.isSamplingEligible == true || (delay.isOngoing && duration >= profilingThreshold)
        let isReportingEligible = previous?.isReportingEligible == true || duration >= reportingThreshold
        let isEligible = isSamplingEligible || isReportingEligible
        guard previous != nil || isEligible else {
            // Remember below-threshold delays because recovery may be the first time they qualify for reporting.
            state = delay.isOngoing ? .ongoing(nil) : .idle
            return nil
        }
        let observedAt = delay.observedAt
        let episode = SentryAppHangEpisode(
            id: previous?.episode.id ?? UUID(),
            startedAt: previous?.episode.startedAt ?? observedAt.addingTimeInterval(-duration.timeInterval),
            observedAt: observedAt,
            foregroundObservationEndedAt: delay.isOngoing ? nil : observedAt,
            backgroundedAt: nil,
            duration: duration,
            outcome: delay.isOngoing ? .ongoing : .recovered
        )
        let update = Update(episode: episode, isSamplingEligible: isSamplingEligible, isReportingEligible: isReportingEligible)
        state = delay.isOngoing ? .ongoing(update) : .idle
        let eligibilityChanged = previous?.isSamplingEligible != isSamplingEligible || previous?.isReportingEligible != isReportingEligible
        let progressed = isReportingEligible && lastProgress.map { delay.duration - $0 >= 1 } == true
        guard !delay.isOngoing || eligibilityChanged || progressed else { return nil }
        lastProgress = delay.isOngoing ? delay.duration : nil
        return update
    }

    /// Only keep a reportable episode after deactivation. Its final duration is the last observed foreground delay.
    mutating func pause(backgrounded: Bool, at date: Date) -> (retained: Bool, update: Update?) {
        isActive = false
        lastProgress = nil
        let outcome: SentryAppHangEpisode.Outcome = backgrounded ? .backgrounded : .paused
        switch state {
        case .ongoing(let foreground?) where foreground.isReportingEligible:
            let update = endingObservation(of: foreground, with: outcome, at: date)
            state = .awaitingRecovery(update)
            return (true, update)
        case .awaitingRecovery(let foreground):
            guard backgrounded, foreground.episode.outcome == .paused else { return (true, nil) }
            let update = endingObservation(of: foreground, with: .backgrounded, at: date)
            state = .awaitingRecovery(update)
            return (true, update)
        case .ongoing(let foreground):
            state = .inactive
            return (false, foreground.map { endingObservation(of: $0, with: .interrupted, at: date) })
        default:
            state = .inactive
            return (false, nil)
        }
    }

    mutating func resume() {
        isActive = true
        if case .inactive = state { state = .idle }
    }

    mutating func interrupt(at date: Date) -> Update? {
        defer { state = .inactive }
        switch state {
        case .ongoing(let episode?), .awaitingRecovery(let episode):
            return endingObservation(of: episode, with: .interrupted, at: date)
        default:
            return nil
        }
    }

    private func endingObservation(of update: Update, with outcome: SentryAppHangEpisode.Outcome, at observedAt: Date) -> Update {
        let episode = update.episode
        let ended = SentryAppHangEpisode(
            id: episode.id,
            startedAt: episode.startedAt,
            observedAt: observedAt,
            foregroundObservationEndedAt: episode.foregroundObservationEndedAt ?? observedAt,
            backgroundedAt: outcome == .backgrounded ? observedAt : episode.backgroundedAt,
            duration: episode.duration,
            outcome: outcome
        )
        return Update(episode: ended, isSamplingEligible: update.isSamplingEligible, isReportingEligible: update.isReportingEligible)
    }
}
