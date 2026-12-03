#import "SentryDefines.h"
#import "SentrySpanInternal.h"

NS_ASSUME_NONNULL_BEGIN

@interface SentryNoOpSpan : SentrySpanInternal
SENTRY_NO_INIT

+ (instancetype)shared;

@property (nonatomic, readonly) SENTRY_SWIFT_MIGRATION_ID(SentrySpanContext) context;
@property (readonly) BOOL isFinished;

@end

NS_ASSUME_NONNULL_END
