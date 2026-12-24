#import "SentryDefines.h"

// App start measurements are only relevant on platforms with UIKit (iOS, tvOS), where
// UIApplicationDidFinishLaunching defines the app start lifecycle.
#if SENTRY_HAS_UIKIT

NS_ASSUME_NONNULL_BEGIN

/**
 * Holds the app start trace ID and the first screen name that standalone app start transactions
 * and the first UIViewController transaction share.
 */
@interface SentryAppStartMeasurementProvider : NSObject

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
