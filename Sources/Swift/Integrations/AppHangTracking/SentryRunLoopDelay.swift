import Foundation

/// A snapshot of a detected main run loop delay, reported to observers each polling interval while ongoing
/// and once more with ``isOngoing`` set to `false` when the delay ends.
struct SentryRunLoopDelay {
    /// Elapsed time since the iteration began, measured with system uptime.
    let duration: TimeInterval
    let isOngoing: Bool

    /// Wall-clock time of the poll, shared by every observer regardless of delivery order.
    let observedAt: Date
}
