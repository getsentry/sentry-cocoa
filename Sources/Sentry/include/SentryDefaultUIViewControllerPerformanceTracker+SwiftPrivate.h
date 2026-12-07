#import "SentryDefaultUIViewControllerPerformanceTracker.h"

#if SENTRY_HAS_UIKIT

NS_ASSUME_NONNULL_BEGIN

// Swift can see this header. `transactionId` stays untyped so Swift does not import `SpanId` twice.
@interface SentryDefaultUIViewControllerPerformanceTracker ()

- (SentryObjCSwiftUISpanHelper *)startTimeToDisplayTrackerForScreen:(NSString *)screenName
                                                 waitForFullDisplay:(BOOL)waitForFullDisplay
                                                      transactionId:(SENTRY_SWIFT_MIGRATION_ID(
                                                                        SentrySpanId))transactionId;

+ (SentryObjCSwiftUISpanHelper *)startTimeToDisplayTrackerForScreen:(NSString *)screenName
                                                 waitForFullDisplay:(BOOL)waitForFullDisplay
                                                      transactionId:(SENTRY_SWIFT_MIGRATION_ID(
                                                                        SentrySpanId))transactionId;

@end

NS_ASSUME_NONNULL_END

#endif // SENTRY_HAS_UIKIT
