#import "SentryDefines.h"

@class SentryInAppLogic;

NS_ASSUME_NONNULL_BEGIN

@interface SentryCrashStackEntryMapper : NSObject
SENTRY_NO_INIT

- (instancetype)initWithInAppLogic:(SENTRY_SWIFT_MIGRATION_ID(SentryInAppLogic))inAppLogic;

/** Maps a plain instruction address. Only call after all target threads have resumed. */
- (SENTRY_SWIFT_MIGRATION_ID(SentryFrame))mapAddress:(uintptr_t)address
    NS_SWIFT_NAME(mapAddressObject(_:));

@end

NS_ASSUME_NONNULL_END
