#import <Foundation/Foundation.h>
#if !__has_include(<SentryObjC/SentryObjCDefines.h>)
#    import "SentryObjCDefines.h"
#else
#    import <SentryObjC/SentryObjCDefines.h>
#endif

@class SentryObjCStacktrace;

NS_ASSUME_NONNULL_BEGIN

/// Stack trace APIs for Sentry hybrid SDKs.
///
/// These methods may change in any minor release without deprecation.
@interface SentryObjCInternalStacktraceApi : NSObject
SENTRY_NO_INIT

/// Creates a stack trace from return addresses, such as @c NSException.callStackReturnAddresses.
///
/// The frames contain the instruction address, the binary image and whether they are in-app, using
/// the @c inAppIncludes of the current SDK options. They have no function names, because Sentry
/// symbolicates them.
///
/// @param addresses The return addresses, ordered from the youngest to the oldest call.
/// @return The stack trace, or @c nil if @c addresses is empty.
- (nullable SentryObjCStacktrace *)stacktraceFromReturnAddresses:(NSArray<NSNumber *> *)addresses;

@end

NS_ASSUME_NONNULL_END
