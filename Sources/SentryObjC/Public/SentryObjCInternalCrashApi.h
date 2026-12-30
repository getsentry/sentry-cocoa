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

@end

NS_ASSUME_NONNULL_END
