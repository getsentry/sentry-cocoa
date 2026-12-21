#import "SentryProfilingConditionals.h"

#if SENTRY_TARGET_PROFILING_SUPPORTED

#    import "SentryProfilingId.h"
#    import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef struct {
    NSTimeInterval endTimestamp;
    uint64_t durationNanoseconds;
} SentryCustomProfileFrame;

typedef SentryCustomProfileFrame (^SentryCustomProfileFrameProvider)(BOOL frozen, NSInteger index);

FOUNDATION_EXPORT NSString *const kSentryNotificationContinuousProfileStarted;

/**
 * An interface to the new continuous profiling implementation.
 */
@interface SentryContinuousProfiler : NSObject

/** Start a continuous  profiling session if one doesn't already exist. */
+ (void)start;

+ (BOOL)isCurrentlyProfiling;

/** Stop a continuous profiling session if there is one ongoing. */
+ (void)stop;

+ (nullable SentryProfilingId *)currentProfilerID;

@property (class, nonatomic) BOOL useCustomFrameMeasurements;

// Reads bounded slices under the chunk lock. The provider must only index the
// supplied frames and must not call back into the profiler.
+ (void)recordFrameMeasurementsWithSlowCount:(NSInteger)slowCount
                                 frozenCount:(NSInteger)frozenCount
                                    provider:(NS_NOESCAPE SentryCustomProfileFrameProvider)provider
    NS_SWIFT_NAME(recordFrameMeasurements(slowCount:frozenCount:provider:));

@end

NS_ASSUME_NONNULL_END

#endif // SENTRY_TARGET_PROFILING_SUPPORTED
