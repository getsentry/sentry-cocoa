#import "SentryDefines.h"
#import "SentryProfilingConditionals.h"
#import "SentryProfilingId.h"
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// SDK-side conversions keep SDK models out of the profiling implementation.
// Plain C entry points also bridge Objective-C++ to Swift under Swift Package Manager.

#ifdef __cplusplus
extern "C" {
#endif

SentryProfilingId *sentry_profilingIdFromSentryId(SENTRY_SWIFT_MIGRATION_ID(SentryId) sentryID);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
