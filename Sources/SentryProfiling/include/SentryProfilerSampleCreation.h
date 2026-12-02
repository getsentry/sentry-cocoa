#import "SentryProfilerMutableState.h"
#import "SentryProfilingSample.h"
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/**
 * Creates a profiler sample from a stack of frame indices and appends the stack to state if new.
 */
FOUNDATION_EXPORT SentryProfilingSample *sentry_profilerSampleWithStack(NSArray<NSNumber *> *stack,
    uint64_t absoluteTimestamp, NSTimeInterval absoluteNSDateInterval, uint64_t threadID,
    SentryProfilerMutableState *state);

NS_ASSUME_NONNULL_END
