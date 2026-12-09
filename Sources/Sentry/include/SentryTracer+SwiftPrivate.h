#import "SentryTracer.h"

NS_ASSUME_NONNULL_BEGIN

// Swift can see this header. `parentId` stays untyped so Swift does not import `SpanId` twice.
@interface SentryTracer ()

- (SENTRY_SWIFT_MIGRATION_ID(SentrySpan))startChildWithParentId:(SENTRY_SWIFT_MIGRATION_ID(
                                                                    SentrySpanId))parentId
                                                      operation:(NSString *)operation
                                                    description:(nullable NSString *)description
    NS_SWIFT_NAME(startChild(parentId:operation:description:));

@end

NS_ASSUME_NONNULL_END
