#import "SentryDefines.h"

// App start measurements are only relevant on platforms with UIKit (iOS, tvOS), where
// UIApplicationDidFinishLaunching defines the app start lifecycle.
#if SENTRY_HAS_UIKIT

NS_ASSUME_NONNULL_BEGIN

@class SentryAppStartMeasurement;

/**
 * Provides the app start measurement for attaching to the first UI load transaction.
 *
 * This class still reads the measurement from @c SentrySDKInternal because multiple places in the
 * SDK rely on that storage. Moving storage here would expand the scope of this refactoring; the
 * goal is to extract the measurement-providing logic out of @c SentryTracer to reduce its size.
 */
@interface SentryAppStartMeasurementProvider : NSObject

+ (nullable SentryAppStartMeasurement *)appStartMeasurementForOperation:(NSString *)operation
                                                         startTimestamp:
                                                             (nullable NSDate *)startTimestamp;

/**
 * Marks the app start measurement as read so subsequent calls to
 * @c appStartMeasurementForOperation:startTimestamp: return @c nil.
 * Used by standalone app start transactions that carry their own measurement.
 */
+ (void)markAsRead;

/**
 * Pre-generated trace ID for the app start trace. Set early during SDK init so both
 * the standalone app start transaction and the first UIViewController transaction
 * share the same trace.
 */
+ (void)setAppStartTraceId:(SENTRY_SWIFT_MIGRATION_ID(SentryId)_Nullable)traceId
    NS_SWIFT_NAME(setAppStartTrace(_:));

/**
 * Returns the app start trace ID without clearing it.
 */
+ (SENTRY_SWIFT_MIGRATION_ID(SentryId)_Nullable)appStartTraceId;

/**
 * Atomically reads and clears the app start trace ID. Use this when a consumer
 * should only receive the trace ID once (e.g., @c SentryPerformanceTracker).
 */
+ (SENTRY_SWIFT_MIGRATION_ID(SentryId)_Nullable)consumeAppStartTraceId;

/**
 * Stores the name of the first UIViewController rendered during app launch.
 * Used by standalone app start transactions to set the @c app.vitals.start.screen attribute.
 */
+ (void)setAppStartScreen:(nullable NSString *)screenName;
+ (nullable NSString *)consumeAppStartScreen;

#    if defined(DEBUG) // Test support.
+ (void)reset;
#    endif

@end

NS_ASSUME_NONNULL_END

#endif // SENTRY_HAS_UIKIT
