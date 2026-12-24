#import "SentryAppStartMeasurementProvider.h"

#if SENTRY_HAS_UIKIT

#    import "SentrySwift.h"

NS_ASSUME_NONNULL_BEGIN

static NSObject *appStartMeasurementLock;
static SentryId *_Nullable appStartTraceId;
static NSString *_Nullable appStartScreen;

@implementation SentryAppStartMeasurementProvider

+ (void)initialize
{
    if (self == [SentryAppStartMeasurementProvider class]) {
        appStartMeasurementLock = [[NSObject alloc] init];
    }
}

+ (void)setAppStartTraceId:(SENTRY_SWIFT_MIGRATION_ID(SentryId)_Nullable)traceId
{
    @synchronized(appStartMeasurementLock) {
        appStartTraceId = traceId;
    }
}

+ (SENTRY_SWIFT_MIGRATION_ID(SentryId)_Nullable)consumeAppStartTraceId
{
    @synchronized(appStartMeasurementLock) {
        SentryId *traceId = appStartTraceId;
        appStartTraceId = nil;
        return traceId;
    }
}

+ (void)setAppStartScreen:(nullable NSString *)screenName
{
    @synchronized(appStartMeasurementLock) {
        if (appStartScreen == nil) {
            appStartScreen = [screenName copy];
        }
    }
}

+ (nullable NSString *)consumeAppStartScreen
{
    @synchronized(appStartMeasurementLock) {
        NSString *name = appStartScreen;
        appStartScreen = nil;
        return name;
    }
}

+ (SENTRY_SWIFT_MIGRATION_ID(SentryId)_Nullable)appStartTraceId
{
    @synchronized(appStartMeasurementLock) {
        return appStartTraceId;
    }
}

#    if defined(DEBUG) // Test support.
+ (void)reset
{
    @synchronized(appStartMeasurementLock) {
        appStartTraceId = nil;
        appStartScreen = nil;
    }
}
#    endif

@end

NS_ASSUME_NONNULL_END

#endif // SENTRY_HAS_UIKIT
