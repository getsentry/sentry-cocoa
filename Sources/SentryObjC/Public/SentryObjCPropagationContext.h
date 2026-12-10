#import <Foundation/Foundation.h>
#if !__has_include(<SentryObjC/SentryObjCDefines.h>)
#    import "SentryObjCDefines.h"
#else
#    import <SentryObjC/SentryObjCDefines.h>
#endif

@class SentryObjCId;
@class SentryObjCSpanId;

NS_ASSUME_NONNULL_BEGIN

/**
 * The trace the SDK continues when no span is bound to the scope.
 * Events, logs, and outgoing requests captured without an active span use this trace.
 */
@interface SentryObjCPropagationContext : NSObject
SENTRY_NO_INIT

/// The id of the trace.
@property (nonatomic, readonly, strong) SentryObjCId *traceId;

/// The id of the span that acts as the parent of data captured without an active span.
@property (nonatomic, readonly, strong) SentryObjCSpanId *spanId;

@end

NS_ASSUME_NONNULL_END
