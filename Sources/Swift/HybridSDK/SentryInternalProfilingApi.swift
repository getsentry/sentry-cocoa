// swiftlint:disable missing_docs
internal import _SentryPrivate
import Foundation

#if !(os(watchOS) || os(tvOS) || os(visionOS))

/// Provides profiling operations for hybrid SDKs.
public struct SentryInternalProfilingApi {

    typealias Dependencies = DateProviderProvider

    private let dateProvider: SentryCurrentDateProvider

    init(dependencies: Dependencies) {
        self.dateProvider = dependencies.dateProvider
    }

    /// The `profiler_id` used in chunks from the current continuous profiler, or `nil` when inactive.
    /// A stop request keeps the ID available until the current chunk finishes.
    public var currentProfilerId: String? {
        SentryContinuousProfiler.currentProfilerID()?.stringValue
    }

    /// Uses only the hybrid SDK's slow and frozen frames for continuous profile chunks.
    /// Chunks omit `screen_frame_rates` and never fall back to native measurements when
    /// the hybrid SDK reports no frames. Disabling this discards pending measurements.
    /// Native frame tracking for spans, app hangs and trace profiles is unaffected.
    @_spi(Private)
    public var useCustomFrameMeasurements: Bool {
        get { SentryContinuousProfiler.useCustomFrameMeasurements }
        nonmutating set { SentryContinuousProfiler.useCustomFrameMeasurements = newValue }
    }

    /// Supply each category in chronological order across batches, with end times in Unix
    /// seconds and durations in nanoseconds. Each chunk accepts up to 8,192 slow frames
    /// and 8,192 frozen frames. Only frames ending in the current chunk count toward
    /// these limits. Late frames from a previous chunk are discarded.
    @_spi(Private)
    public func recordFrameMeasurements(
        slowFrames: [(endTimestamp: TimeInterval, durationNanoseconds: UInt64)],
        frozenFrames: [(endTimestamp: TimeInterval, durationNanoseconds: UInt64)]
    ) {
        SentryContinuousProfiler.recordFrameMeasurements(
            slowCount: slowFrames.count, frozenCount: frozenFrames.count
        ) { frozen, index in
            let frame = frozen ? frozenFrames[index] : slowFrames[index]
            return SentryCustomProfileFrame(endTimestamp: frame.endTimestamp, durationNanoseconds: frame.durationNanoseconds)
        }
    }

    /// Starts a profiler session for the given trace ID.
    /// Returns the system time when the profiler session started.
    public func start(for traceId: SentryId) -> UInt64 {
        SentryTraceProfiler.start(withTracer: sentry_profilingIdFromSentryId(traceId))
        return dateProvider.systemTime()
    }

    /// Collects profiler data between the given system times for the trace.
    /// This also discards the profiler. Returns `nil` if no data is available.
    public func collect(between startTime: UInt64, and endTime: UInt64, for traceId: SentryId) -> [String: Any]? {
        SentryProfileCollector.collectProfileBetween(startTime, and: endTime, forTrace: traceId) as? [String: Any]
    }

    /// Discards the profiler session for the given trace ID without collecting data.
    public func discard(for traceId: SentryId) {
        sentry_discardProfilerCorrelatedToTrace(sentry_profilingIdFromSentryId(traceId))
    }
}

#endif
// swiftlint:enable missing_docs
