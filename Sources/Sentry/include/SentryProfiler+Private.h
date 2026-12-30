#import "SentryProfilingConditionals.h"

#if SENTRY_TARGET_PROFILING_SUPPORTED

#    import "SentryDefines.h"
#    import "SentryProfilerDefines.h"
#    import "SentryProfilingId.h"

@class SentryEnvelopeItem;
@class SentryHubInternal;
@class SentryMetricProfiler;
@class SentryProfilerState;
@class SentryTransaction;

#    if SENTRY_HAS_UIKIT
@class SentryFramesTracker;
@class SentryProfilingFrameMeasurements;
#    endif // SENTRY_HAS_UIKIT

NS_ASSUME_NONNULL_BEGIN

SENTRY_EXTERN BOOL sentry_isLaunchProfileCorrelatedToTraces(void);

/**
 * A wrapper around the low-level components used to gather sampled backtrace profiles.
 * @warning A main assumption is that profile start/stop must be contained within range of time of
 * the first concurrent transaction's start time and last one's end time.
 */
@interface SentryProfiler : NSObject

/**
 * The Flutter SDK opts in to accepting 8-byte-aligned frame pointers on ARM64.
 * This applies to all sampled threads because alignment alone cannot identify Dart frames.
 */
@property (class, atomic) BOOL flutterMode;

/** Value of flutterMode when this sampling profiler started. */
@property (nonatomic, readonly) BOOL usesFlutterMode;

@property (strong, nonatomic) SentryProfilingId *profilerId;
@property (strong, nonatomic) SentryProfilerState *state;
@property (assign, nonatomic) SentryProfilerTruncationReason truncationReason;
@property (strong, nonatomic) SentryMetricProfiler *metricProfiler;

#    if SENTRY_HAS_UIKIT
/**
 * @note This property is only needed for trace profiling, to store the appropriate GPU data per
 * profiler instance when there might be multiple profiler instances all waiting for their linked
 * transactions to finish. Once we move to continuous profiling only, this won't be needed as the
 * data can be directly marshaled to the serialization function.
 */
@property (strong, nonatomic, nullable) SentryProfilingFrameMeasurements *screenFrameData;
#    endif // SENTRY_HAS_UIKIT

SENTRY_NO_INIT

- (instancetype)initWithMode:(SentryProfilerMode)mode;

/**
 * Stop the profiler if it is running.
 */
- (void)stopForReason:(SentryProfilerTruncationReason)reason;

/**
 * Whether the profiler instance is currently running. If not, then it probably timed out or aborted
 * due to app backgrounding and is being kept alive while its associated transactions finish so they
 * can query for its profile data. */
- (BOOL)isRunning;

@end

NS_ASSUME_NONNULL_END

#endif // SENTRY_TARGET_PROFILING_SUPPORTED
