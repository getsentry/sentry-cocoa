#import "SentrySpanInternal.h"

NS_ASSUME_NONNULL_BEGIN

// SentryFrame is a Swift class. This header is visible to Swift, so the property
// is untyped here. Swift reads it back as [Frame] from one cast.
@interface SentrySpanInternal ()

/**
 * Frames of the stack trace associated with the span.
 */
@property (nullable, nonatomic, strong)
    NSArray<SENTRY_SWIFT_MIGRATION_ID(SentryFrame)> *frames NS_SWIFT_NAME(framesObject);

@end

NS_ASSUME_NONNULL_END
