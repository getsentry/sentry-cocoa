#import "SentryDefines.h"
#import "SentryInternalSerializable.h"
#import "SentryProfilingConditionals.h"
#import "SentrySampleDecision.h"
#import "SentrySpanStatus.h"

NS_ASSUME_NONNULL_BEGIN

@class SentryFrame;
@class SentryId;
@class SentrySpanId;
@class SentryTracer;

#if SENTRY_HAS_UIKIT
@class SentryFramesTracker;
#endif // SENTRY_HAS_UIKIT

// This class used to be named SentrySpan, but it was renamed to SentrySpanInternal to avoid
// confusion with the public SentrySpan protocol.
@interface SentrySpanInternal : NSObject <SentryInternalSerializable>
SENTRY_NO_INIT

/**
 * Determines which trace the Span belongs to.
 */
@property (nonatomic) SentryId *traceId;

/**
 * Span id.
 */
@property (nonatomic) SentrySpanId *spanId;

/**
 * Id of a parent span.
 */
@property (nullable, nonatomic) SentrySpanId *parentSpanId;

/**
 * If trace is sampled.
 */
@property (nonatomic) SentrySampleDecision sampled;

/**
 * Short code identifying the type of operation the span is measuring.
 */
@property (nonatomic, copy) NSString *operation;

/**
 * Longer description of the span's operation, which uniquely identifies the span but is
 * consistent across instances of the span.
 */
@property (nullable, nonatomic, copy) NSString *spanDescription;

/**
 * The origin of the span indicates what created the span.
 *
 * @note Gets set by the SDK. It is not expected to be set manually by users. Although the protocol
 * allows this value to be optional, we make it nonnullable as we always send the value.
 *
 * @see <https://develop.sentry.dev/sdk/performance/trace-origin>
 */
@property (nonatomic, copy) NSString *origin;

/**
 * Describes the status of the Transaction.
 */
@property (nonatomic) SentrySpanStatus status;

/**
 * The timestamp of which the span ended.
 * @note The accessors are synchronized together with @c isFinished because the tracer reads the
 * timestamps of finished child spans from another thread.
 */
@property (nullable, nonatomic, strong) NSDate *timestamp;

/**
 * The start time of the span.
 */
@property (nullable, nonatomic, strong) NSDate *startTimestamp;

/**
 * Whether the span is finished.
 */
@property (readonly) BOOL isFinished;

/**
 * Finishes the span. Declared here because this header cannot import the Swift Span protocol,
 * and Objective-C callers invoke these selectors directly. Hidden from Swift so they do not
 * duplicate the protocol methods.
 */
- (void)finish NS_SWIFT_UNAVAILABLE("Use Span.finish()");
- (void)finishWithStatus:(SentrySpanStatus)status NS_SWIFT_UNAVAILABLE("Use Span.finish(status:)");

/**
 * An arbitrary mapping of additional metadata of the span.
 */
@property (readonly) NSDictionary<NSString *, id> *data;

/**
 * Key-value pairs holding additional data about the span.
 */
@property (readonly) NSDictionary<NSString *, NSString *> *tags;

/**
 * The Transaction this span is associated with.
 */
@property (nullable, nonatomic, readonly, weak) SentryTracer *tracer;

/**
 * Frames of the stack trace associated with the span.
 */
@property (nullable, nonatomic, strong) NSArray<SentryFrame *> *frames;
@property (nonatomic, strong, readonly) SENTRY_SWIFT_MIGRATION_ID(SentryFeatureFlagBufferWrapper)
    featureFlagBuffer;

- (void)addFeatureFlagWithName:(NSString *)name
                        result:(BOOL)result NS_SWIFT_NAME(addFeatureFlagInternal(name:result:));

/**
 * Init a @c SentrySpan with given transaction and context.
 * @param transaction The @c SentryTracer managing the transaction this span is associated with.
 * @param context This span context information.
 */
- (instancetype)initWithTracer:(SentryTracer *)transaction
                       context:(SENTRY_SWIFT_MIGRATION_ID(SentrySpanContext))context
#if SENTRY_HAS_UIKIT
                 framesTracker:
                     (nullable SENTRY_SWIFT_MIGRATION_ID(SentryFramesTracker))framesTracker;
#endif // SENTRY_HAS_UIKIT
;

/**
 * Init a @c SentrySpan with given context.
 * @param context This span context information.
 */
- (instancetype)initWithContext:(SENTRY_SWIFT_MIGRATION_ID(SentrySpanContext))context
#if SENTRY_HAS_UIKIT
                  framesTracker:(nullable SentryFramesTracker *)framesTracker;
#endif // SENTRY_HAS_UIKIT
;

@end

NS_ASSUME_NONNULL_END
