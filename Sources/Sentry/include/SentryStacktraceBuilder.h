#import "SentryDefines.h"
#import <Foundation/Foundation.h>

@class SentryCrashStackEntryMapper;
@class SentryFrame;

NS_ASSUME_NONNULL_BEGIN

/** Uses KSCrash internally to retrieve the stacktrace.
 */
@interface SentryStacktraceBuilder : NSObject
SENTRY_NO_INIT

- (id)initWithCrashStackEntryMapper:(SentryCrashStackEntryMapper *)crashStackEntryMapper;

// Return values are `id` so this Swift-visible header does not name the Swift class.
/**
 * Builds the stacktrace for the current thread using async safe functions, removing frames from the
 * SentrySDK until frames from a different package are found. When including Sentry via the Swift
 * Package Manager the package is the same as the application that includes Sentry. In this case the
 * full stacktrace is returned without skipping frames.
 */
- (SENTRY_SWIFT_MIGRATION_ID(SentryStacktrace))buildStacktraceForCurrentThread NS_SWIFT_NAME(buildStacktraceForCurrentThreadObject());

/**
 * Retrieve the stacktrace for the current thread using native API, removing frames from the
 * SentrySDK until frames from a different package are found. When including Sentry via the Swift
 * Package Manager the package is the same as the application that includes Sentry. In this case the
 * full stacktrace is returned without skipping frames.
 * This function is not async safe but is faster than the 'buildStacktraceForCurrentThread'
 * alternative.
 */
- (nullable SENTRY_SWIFT_MIGRATION_ID(SentryStacktrace))
    buildStacktraceForCurrentThreadAsyncUnsafe NS_SWIFT_NAME(buildStacktraceForCurrentThreadAsyncUnsafeObject());

/** Maps youngest-to-oldest instruction addresses after all target threads have resumed. */
- (SENTRY_SWIFT_MIGRATION_ID(SentryStacktrace))buildStackTraceFromAddresses:
    (NSArray<NSNumber *> *)addresses NS_SWIFT_NAME(buildStackTraceFromAddressesObject(_:));
/**
 * Builds a stacktrace with the provided frames
 */
+ (SENTRY_SWIFT_MIGRATION_ID(SentryStacktrace))buildStacktraceFromFrames:
    (NSArray<SentryFrame *> *)frames NS_SWIFT_NAME(buildStacktraceFromFramesObject(_:));
@end

NS_ASSUME_NONNULL_END
