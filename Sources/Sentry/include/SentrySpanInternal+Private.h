#import "SentrySpanInternal.h"

#import "SentryProfilingConditionals.h"
#import "SentrySwift.h"

static NSString *_Nonnull const kSentrySpanStatusSerializationKey = @"status";

// Visible to .m files only. The public header cannot import the generated Swift header.
// These properties stay concrete so Objective-C can call `SentrySpanId` members. Declare them
// before the protocol conformance: `SentrySpan` already requires readwrite `spanId` properties,
// and a class extension cannot redeclare those.
@interface SentrySpanInternal ()

@property (nonatomic, strong) SentrySpanId *_Nonnull spanId;
@property (nonatomic, strong, nullable) SentrySpanId *parentSpanId;

@end

@interface SentrySpanInternal () <SentrySpan>

#if SENTRY_TARGET_PROFILING_SUPPORTED
@property (copy, nonatomic) NSString *_Nullable profileSessionID;
#endif //  SENTRY_TARGET_PROFILING_SUPPORTED

@end
