import Foundation

/// An update about a single main run-loop delay observed by App Hangs V3.
struct SentryAppHangEpisode {
    enum Outcome: UInt64 {
        /// The main run loop has not returned to waiting.
        case ongoing = 1
        /// The tracker observed the main run loop return to waiting.
        case recovered = 4
        /// The app lost activity. Keep the foreground evidence but no longer count elapsed time.
        case paused = 2
        /// UIKit confirmed the app entered the background. This is not recovery.
        case backgrounded = 3
        /// Observation ended without seeing recovery, for example after SDK shutdown.
        case interrupted = 5
    }

    /// Stable identifier shared by all updates and diagnostics for this delay.
    let id: UUID

    /// Estimated start of the run-loop iteration, calculated once from the first
    /// eligible observation and its measured duration.
    let startedAt: Date

    /// When the tracker observed this update. For recovery this can be later
    /// than the actual end of the delay, especially after backgrounding.
    var observedAt: Date

    /// When foreground observation first stopped, or nil while it continues.
    /// Later backgrounding or recovery does not move this timestamp.
    let foregroundObservationEndedAt: Date?

    /// When the app entered the background during this episode, if observed.
    /// Losing activity alone does not establish that the app backgrounded.
    let backgroundedAt: Date?

    /// Measured foreground duration of the delay. Once observation stops, this
    /// excludes any time spent waiting for confirmation of recovery.
    var duration: SentryDuration

    /// The observed state of the delay, not a prediction of whether it will be fatal.
    let outcome: Outcome

    var recoveryObservedAt: Date? {
        outcome == .recovered ? observedAt : nil
    }
}
