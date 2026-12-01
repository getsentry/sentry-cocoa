#import "SentryDefines.h"
#import "SentrySpanInternal.h"
#import "SentrySpanProtocol.h"

NS_ASSUME_NONNULL_BEGIN

@interface SentryNoOpSpan : SentrySpanInternal
SENTRY_NO_INIT

+ (instancetype)shared;

@property (nonatomic, readonly) SENTRY_SWIFT_MIGRATION_ID(SentrySpanContext) context;
@property (readonly) BOOL isFinished;
@property (nullable, readonly) NSDictionary<NSString *, id> *data;
@property (readonly) NSDictionary<NSString *, NSString *> *tags;

@end

NS_ASSUME_NONNULL_END
