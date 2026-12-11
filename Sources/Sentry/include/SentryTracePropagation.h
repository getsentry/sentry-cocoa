#import "SentryDefines.h"

NS_ASSUME_NONNULL_BEGIN

@interface SentryTracePropagation : NSObject

+ (void)addBaggageHeader:(nullable SENTRY_SWIFT_MIGRATION_ID(SentryBaggage))baggage
                traceHeader:(SENTRY_SWIFT_MIGRATION_ID(SentryTraceHeader))traceHeader
       propagateTraceparent:(BOOL)propagateTraceparent
    tracePropagationTargets:(NSArray *_Nullable)tracePropagationTargets
                  toRequest:(NSURLSessionTask *)sessionTask;

+ (BOOL)isTargetMatch:(NSURL *)URL withTargets:(NSArray *)targets;

@end

NS_ASSUME_NONNULL_END
