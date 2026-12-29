#import "SentryNoOpSpan.h"
#import "SentryInternalSerializable.h"
#import "SentrySpanInternal+Private.h"
#import "SentrySwift.h"
#import "SentryTraceOrigin.h"

NS_ASSUME_NONNULL_BEGIN

@implementation SentryNoOpSpan

+ (instancetype)shared
{
    static SentryNoOpSpan *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ instance = [[self alloc] init]; });
    return instance;
}

- (instancetype)init
{
    return [super init];
}

// The no-op span is a shared singleton returned from startChild, so callers such as the network
// tracker write to it from many threads. Return fixed defaults and ignore every write, so the
// span never stores values and concurrent writes cannot race on the nonatomic properties.

- (SentryId *)traceId
{
    return SentryId.empty;
}

- (void)setTraceId:(SentryId *)traceId
{
}

- (SentrySpanId *)spanId
{
    return SentrySpanId.empty;
}

- (void)setSpanId:(SentrySpanId *)spanId
{
}

- (nullable SentrySpanId *)parentSpanId
{
    return nil;
}

- (void)setParentSpanId:(nullable SentrySpanId *)parentSpanId
{
}

- (SENTRY_SWIFT_MIGRATION_VALUE(SentrySampleDecision))sampled
{
    return kSentrySampleDecisionUndecided;
}

- (void)setSampled:(SENTRY_SWIFT_MIGRATION_VALUE(SentrySampleDecision))sampled
{
}

- (NSString *)operation
{
    return @"";
}

- (void)setOperation:(NSString *)operation
{
}

- (NSString *)origin
{
    return SentryTraceOriginManual;
}

- (void)setOrigin:(NSString *)origin
{
}

- (nullable NSString *)spanDescription
{
    return nil;
}

- (void)setSpanDescription:(nullable NSString *)spanDescription
{
}

- (SentrySpanStatus)status
{
    return kSentrySpanStatusUndefined;
}

- (void)setStatus:(SentrySpanStatus)status
{
}

- (nullable NSDate *)timestamp
{
    return nil;
}

- (void)setTimestamp:(nullable NSDate *)timestamp
{
}

- (nullable NSDate *)startTimestamp
{
    return nil;
}

- (void)setStartTimestamp:(nullable NSDate *)startTimestamp
{
}

- (nullable NSArray<SENTRY_SWIFT_MIGRATION_ID(SentryFrame)> *)frames
{
    return nil;
}

- (void)setFrames:(nullable NSArray<SENTRY_SWIFT_MIGRATION_ID(SentryFrame)> *)frames
{
}

#if SENTRY_TARGET_PROFILING_SUPPORTED
- (nullable NSString *)profileSessionID
{
    return nil;
}

- (void)setProfileSessionID:(nullable NSString *)profileSessionID
{
}
#endif // SENTRY_TARGET_PROFILING_SUPPORTED

- (id<SentrySpan>)startChildWithOperation:(NSString *)operation
{
    return [SentryNoOpSpan shared];
}

- (id<SentrySpan>)startChildWithOperation:(NSString *)operation
                              description:(nullable NSString *)description
{
    return [SentryNoOpSpan shared];
}

- (void)setDataValue:(nullable id)value forKey:(NSString *)key
{
}

- (void)removeDataForKey:(NSString *)key
{
}

- (NSDictionary<NSString *, id> *)data
{
    return @{ };
}

- (void)setTagValue:(NSString *)value forKey:(NSString *)key
{
}

- (void)removeTagForKey:(NSString *)key
{
}

- (void)setMeasurement:(NSString *)name value:(NSNumber *)value
{
}

- (void)setMeasurement:(NSString *)name value:(NSNumber *)value unit:(SentryMeasurementUnit *)unit
{
}

- (NSDictionary<NSString *, id> *)tags
{
    return @{ };
}

- (BOOL)isFinished
{
    return NO;
}

- (void)finish
{
}

- (void)finishWithStatus:(SentrySpanStatus)status
{
}

- (SentryTraceHeader *)toTraceHeader
{
    return [[SentryTraceHeader alloc] initWithTraceId:self.traceId
                                               spanId:self.spanId
                                              sampled:self.sampled];
}

- (NSDictionary *)serialize
{
    return @{ };
}

@end

NS_ASSUME_NONNULL_END
