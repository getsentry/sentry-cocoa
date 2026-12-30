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

    /// Applies Flutter stack walking rules to all threads in newly started profilers.
    /// On ARM64, the profiler accepts 8-byte-aligned frame pointers. On all architectures,
    /// it keeps the innermost 128 frames when a stack exceeds the depth limit.
    ///
    /// Set this before calling `SentrySDK.start` so launch profiling uses it on the
    /// next app launch. Changing it leaves a running sampler unchanged, even on
    /// repeated starts. The setting resets on SDK close.
    @_spi(Private)
    public var flutterMode: Bool {
        get { SentryProfiler.flutterMode }
        nonmutating set { SentryProfiler.flutterMode = newValue }
    }

    /// The `profiler_id` used in chunks from the current continuous profiler, or `nil` when inactive.
    /// A stop request keeps the ID available until the current chunk finishes.
    public var currentProfilerId: String? {
        SentryContinuousProfiler.currentProfilerID()?.stringValue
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
