#import "SentryStacktraceBuilder.h"

NS_ASSUME_NONNULL_BEGIN

// SentryFrame is a Swift class. This header is visible to Swift, so the frames
// argument is untyped here. Swift passes frames through one typed wrapper.
@interface SentryStacktraceBuilder ()

/**
 * Builds a stacktrace with the provided frames.
 */
+ (SENTRY_SWIFT_MIGRATION_ID(SentryStacktrace))buildStacktraceFromFrames:
    (NSArray<SENTRY_SWIFT_MIGRATION_ID(SentryFrame)> *)frames
    NS_SWIFT_NAME(buildStacktraceFromFramesObject(_:));

@end

NS_ASSUME_NONNULL_END
