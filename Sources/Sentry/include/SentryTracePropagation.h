#import "SentryDefines.h"

NS_ASSUME_NONNULL_BEGIN

@class SentryURLRequestWrapper;

@interface SentryTracePropagation : NSObject

/**
 * Adds the trace headers to a copy of the request and sets the copy as the task's current request.
 *
 * @param requestWrapper The caller's snapshot of the task's @c currentRequest. The property is
 * volatile, so this method doesn't read it again. It's a wrapper because Swift would bridge an
 * @c NSURLRequest parameter to a @c URLRequest copy.
 */
+ (void)addBaggageHeader:(nullable SENTRY_SWIFT_MIGRATION_ID(SentryBaggage))baggage
                traceHeader:(SENTRY_SWIFT_MIGRATION_ID(SentryTraceHeader))traceHeader
       propagateTraceparent:(BOOL)propagateTraceparent
    tracePropagationTargets:(NSArray *_Nullable)tracePropagationTargets
                 forRequest:(SentryURLRequestWrapper *)requestWrapper
                     onTask:(NSURLSessionTask *)sessionTask;

+ (BOOL)isTargetMatch:(NSURL *)URL withTargets:(NSArray *)targets;

@end

NS_ASSUME_NONNULL_END
