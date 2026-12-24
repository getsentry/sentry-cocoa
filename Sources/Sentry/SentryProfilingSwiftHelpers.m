#import "SentryProfilingSwiftHelpers.h"
#if SENTRY_TARGET_PROFILING_SUPPORTED

#    import "SentrySwift.h"

SentryProfilingId *
sentry_profilingIdFromSentryId(SENTRY_SWIFT_MIGRATION_ID(SentryId) sentryID)
{
    return [[SentryProfilingId alloc] initWithUUID:((SentryId *)sentryID).uuid];
}

#endif // SENTRY_TARGET_PROFILING_SUPPORTED
