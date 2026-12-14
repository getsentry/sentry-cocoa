#import "SentryDefaultUIViewControllerPerformanceTracker.h"

#if SENTRY_HAS_UIKIT

NS_ASSUME_NONNULL_BEGIN

@interface SentryDefaultUIViewControllerPerformanceTracker ()

- (SentryObjCSwiftUISpanHelper *)startTimeToDisplayTrackerForScreen:(NSString *)screenName
                                                 waitForFullDisplay:(BOOL)waitForFullDisplay
                                                      transactionId:(SENTRY_SWIFT_MIGRATION_ID(
                                                                        SentrySpanId))transactionId
    NS_SWIFT_NAME(startTimeToDisplay(forScreen:waitForFullDisplay:transactionId:));

+ (SentryObjCSwiftUISpanHelper *)startTimeToDisplayTrackerForScreen:(NSString *)screenName
                                                 waitForFullDisplay:(BOOL)waitForFullDisplay
                                                      transactionId:(SENTRY_SWIFT_MIGRATION_ID(
                                                                        SentrySpanId))transactionId
    NS_SWIFT_NAME(startTimeToDisplay(forScreen:waitForFullDisplay:transactionId:));

@end

NS_ASSUME_NONNULL_END

#endif // SENTRY_HAS_UIKIT
