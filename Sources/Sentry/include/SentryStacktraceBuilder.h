#import "SentryDefines.h"
#import <Foundation/Foundation.h>

@class SentryCrashStackEntryMapper;
@class SentryFrame;

NS_ASSUME_NONNULL_BEGIN

/**
 * Marks the function that calls this as the place where non-SDK code entered the SDK.
 *
 * Call it first thing in SDK functions that non-SDK code calls and that can lead to a stack capture
 * of the current thread, such as public capture methods and swizzled method replacements.
 *
 * It records the frame and return address of the calling function in thread-local storage. When the
 * SDK later captures the current thread's stack, it removes every frame younger than the return
 * address of the youngest boundary that is still on the stack. This works regardless of how the SDK
 * is linked, because it does not rely on image paths or symbol names.
 *
 * The youngest boundary wins, so user code that runs beneath a marked SDK frame and calls another
 * marked function keeps its frames. A boundary whose function returned is ignored, so callers
 * don't need to clear it.
 *
 * @warning The calling function must not be inlined into non-SDK code, because the frame of that
 * code would then be removed. Swift can't inline a function that calls this one into another
 * module, because this symbol comes from an internal import.
 */
SENTRY_EXTERN void sentry_mark_capture_boundary(void);

/**
 * Same as @c sentry_mark_capture_boundary, but keeps a boundary that is already on the stack.
 *
 * Use it in internal functions that every capture goes through. It is a fallback for entry points
 * without their own marker, and it must not hide the marker of an entry point further up the stack.
 */
SENTRY_EXTERN void sentry_mark_capture_boundary_if_none(void);

/**
 * Returns the return address of the youngest capture boundary that is still on the current
 * thread's stack, or 0 if there is none. It is the first address to keep in a stack capture.
 */
SENTRY_EXTERN uintptr_t sentry_capture_boundary_return_address(void);

/** Uses KSCrash internally to retrieve the stacktrace.
 */
@interface SentryStacktraceBuilder : NSObject
SENTRY_NO_INIT

- (id)initWithCrashStackEntryMapper:(SentryCrashStackEntryMapper *)crashStackEntryMapper;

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
