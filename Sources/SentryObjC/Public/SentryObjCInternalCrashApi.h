#import <Foundation/Foundation.h>
#if !__has_include(<SentryObjC/SentryObjCDefines.h>)
#    import "SentryObjCDefines.h"
#else
#    import <SentryObjC/SentryObjCDefines.h>
#endif

NS_ASSUME_NONNULL_BEGIN

/// Crash reporting APIs for Sentry hybrid SDKs.
///
/// These methods may change in any minor release without deprecation.
@interface SentryObjCInternalCrashApi : NSObject
SENTRY_NO_INIT

/// Whether the SDK reports unhandled C++ exceptions as C++ exceptions. Enabled by default.
///
/// Disable this for runtimes that use C++ exceptions for their own control flow, such as
/// Kotlin/Native, so the runtime can handle them first. If the process still aborts, the SDK
/// reports the resulting @c SIGABRT instead. When disabled, @c enableUnhandledCPPExceptionsV2 has
/// no effect.
///
/// Set this before starting the SDK. Changes apply on the next start, and closing the SDK doesn't
/// reset the value.
@property (nonatomic) BOOL enableUnhandledCPPExceptionReporting;

/// Writes a crash report for @c exception as a fatal, uncaught exception.
///
/// Use this when a managed runtime is about to end the process because of an unhandled exception.
/// The app counts as crashed afterwards and the crash handler stops reporting further crashes, so
/// the caller must terminate the process after this returns. The SDK sends the report on the next
/// launch. Any uncaught exception handler that was set before the SDK started is called too.
///
/// @param exception The exception to report.
/// @return @c YES if the crash handler received the exception. @c NO if the crash handler isn't
///   running, for example because the SDK is closed or @c enableCrashHandler is @c NO. Nothing is
///   reported then, so the caller should store the error in another way.
- (BOOL)reportFatalException:(NSException *)exception;

@end

NS_ASSUME_NONNULL_END
