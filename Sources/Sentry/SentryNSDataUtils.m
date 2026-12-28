#import "SentryNSDataUtils.h"
#import "SentryInternalDefines.h"

NS_ASSUME_NONNULL_BEGIN

NSData *_Nullable sentry_nullTerminated(NSData *_Nullable data)
{
    if (data == nil) {
        return nil;
    }
    NSMutableData *mutable = [NSMutableData dataWithData:SENTRY_UNWRAP_NULLABLE(NSData, data)];
    [mutable appendBytes:"\0" length:1];
    return mutable;
}

NS_ASSUME_NONNULL_END
