#import "SentryClient+SwiftPrivate.h"
#import "SentryClient.h"

// These are forward declarations, the actual enums are implemented in Swift.
typedef NS_ENUM(NSUInteger, SentryDataCategory);
typedef NS_ENUM(NSUInteger, SentryDiscardReason);

@class SentryEnvelope;
@class SentryEnvelopeItem;
@class SentryEvent;
@class SentryHint;
@class SentryReplayEvent;
@class SentryFileManager;
@class SentryReplayRecording;
@class SentryScope;
@class SentrySession;
@class SentryDefaultThreadInspector;

@protocol SentrySessionDelegate <NSObject>

- (nullable SentrySession *)incrementSessionErrors;

@end

NS_ASSUME_NONNULL_BEGIN

@interface SentryClientInternal ()

@property (nonatomic, strong)
    NSMutableArray<id<SentryClientAttachmentProcessor>> *attachmentProcessors;
@property (nonatomic, strong) SentryDefaultThreadInspector *threadInspector;
@property (nonatomic, strong) SentryFileManager *fileManager;
@property (nonatomic, weak, nullable) id<SentrySessionDelegate> sessionDelegate;

/**
 * Needed by hybrid SDKs as react-native to synchronously store an envelope to disk.
 */
- (void)storeEnvelope:(SentryEnvelope *)envelope;

- (void)captureEnvelope:(SentryEnvelope *)envelope;

- (void)recordLostEvent:(SentryDataCategory)category reason:(SentryDiscardReason)reason;
- (void)recordLostEvent:(SentryDataCategory)category
                 reason:(SentryDiscardReason)reason
               quantity:(NSUInteger)quantity;

/// Exposed so Swift (e.g. metrics) can reuse it to drop data when the client is disabled.
/// Broader than `isEnabled` in `SentryClient.h`: `isEnabled` only reflects `close`,
/// while `isDisabled` also returns YES for `options.enabled == false` or no DSN
/// unless Spotlight is enabled.
@property (nonatomic, assign, readonly) BOOL isDisabled;

/// Logs a debug message that data is dropped because the client is disabled. Exposed so Swift
/// (e.g. metrics) logs the same message as event/envelope capture when dropping data.
- (void)logDisabledMessage;

@end

@interface SentryClientInternal (Telemetry)

- (void)_swiftCaptureLog:(NSObject *)log
               withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
    NS_SWIFT_NAME(_swiftCaptureLog(_:with:));

/// Exposes the Telemetry Processor so Swift code can forward metrics directly without crossing the
/// ObjC boundary. SentryMetric is a Swift struct and cannot be passed through ObjC methods, so
/// we use a Swift extension on SentryClientInternal.
/// The return type is `id` (not `id<SentryObjCTelemetryProcessor>`) to avoid a
/// circular dependency: the protocol is defined in Swift and cannot be referenced in ObjC headers
/// that Swift imports.
- (SENTRY_SWIFT_MIGRATION_ID(id<SentryObjCTelemetryProcessor>))getTelemetryProcessor;

/// Records a dropped trace metric. Boxed in `SentryMetricObjC` (typed `id`, same header/Swift
/// constraint as `getTelemetryProcessor` above) because `SentryMetric` is a Swift struct.
- (void)recordDroppedTraceMetricInClientReport:(SENTRY_SWIFT_MIGRATION_ID(SentryMetricObjC))metric;

@end

@interface SentryClientInternal (EventCapturePrivate)

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
                                          withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                            additionalEnvelopeItems:
                                (NSArray<SentryEnvelopeItem *> *)additionalEnvelopeItems
    NS_SWIFT_NAME(capture(event:scope:additionalEnvelopeItems:));

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureError:(NSError *)error
                                          withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                                   attachAllThreads:(nullable NSNumber *)attachAllThreads
    NS_SWIFT_NAME(capture(error:scope:attachAllThreads:));

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureException:(NSException *)exception
                                              withScope:(SENTRY_SWIFT_MIGRATION_ID(
                                                            SentryScope))scope
                                       attachAllThreads:(nullable NSNumber *)attachAllThreads
    NS_SWIFT_NAME(capture(exception:scope:attachAllThreads:));

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureMessage:(NSString *)message
                                            withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                                     attachAllThreads:(nullable NSNumber *)attachAllThreads
    NS_SWIFT_NAME(capture(message:scope:attachAllThreads:));

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
                                          withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                                               hint:(nullable SentryHint *)hint
    NS_SWIFT_NAME(capture(event:scope:hint:));

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureError:(NSError *)error
                                          withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                                               hint:(nullable SentryHint *)hint
    NS_SWIFT_NAME(capture(error:scope:hint:));

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureException:(NSException *)exception
                                              withScope:(SENTRY_SWIFT_MIGRATION_ID(
                                                            SentryScope))scope
                                                   hint:(nullable SentryHint *)hint
    NS_SWIFT_NAME(capture(exception:scope:hint:));

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureMessage:(NSString *)message
                                            withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                                                 hint:(nullable SentryHint *)hint
    NS_SWIFT_NAME(capture(message:scope:hint:));

@end

@interface SentryClientInternal (EventPreparation)

- (nullable SentryEvent *)prepareEvent:(SentryEvent *)event
                             withScope:(SentryScope *)scope
                alwaysAttachStacktrace:(BOOL)alwaysAttachStacktrace;

- (nullable SentryEvent *)prepareEvent:(nullable SentryEvent *)event
                             withScope:(SentryScope *)scope
                alwaysAttachStacktrace:(BOOL)alwaysAttachStacktrace
                          isFatalEvent:(BOOL)isFatalEvent;

- (nullable SentryEvent *)prepareEvent:(nullable SentryEvent *)event
                             withScope:(SentryScope *)scope
                alwaysAttachStacktrace:(BOOL)alwaysAttachStacktrace
                          isFatalEvent:(BOOL)isFatalEvent
                                  hint:(SentryHint *)hint;

- (nullable SentryEvent *)prepareEvent:(nullable SentryEvent *)event
                             withScope:(SentryScope *)scope
                alwaysAttachStacktrace:(BOOL)alwaysAttachStacktrace
                          isFatalEvent:(BOOL)isFatalEvent
                          currentScope:(nullable SentryScope *)currentScope;

- (void)recordPartiallyDroppedSpans:(SentryTransaction *)transaction
                         withReason:(SentryDiscardReason)reason
               withCurrentSpanCount:(NSUInteger *)currentSpanCount;

- (BOOL)isSampled:(nullable NSNumber *)sampleRate;

- (nullable SentryEvent *)callEventProcessors:(SentryEvent *)event;

- (void)recordLost:(BOOL)eventIsNotATransaction reason:(SentryDiscardReason)reason;

- (void)recordLostSpanWithReason:(SentryDiscardReason)reason quantity:(NSUInteger)quantity;

@end

@interface SentryClientInternal (EventSending)

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))sendEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
                                       withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                          alwaysAttachStacktrace:(BOOL)alwaysAttachStacktrace;

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))sendEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
                                       withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                          alwaysAttachStacktrace:(BOOL)alwaysAttachStacktrace
                                            hint:(SentryHint *)hint;

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))sendEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
                                       withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                          alwaysAttachStacktrace:(BOOL)alwaysAttachStacktrace
                                    isFatalEvent:(BOOL)isFatalEvent;

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))sendEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
                                       withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                          alwaysAttachStacktrace:(BOOL)alwaysAttachStacktrace
                                    isFatalEvent:(BOOL)isFatalEvent
                                            hint:(SentryHint *)hint;

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))sendEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
                                       withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                          alwaysAttachStacktrace:(BOOL)alwaysAttachStacktrace
                                    isFatalEvent:(BOOL)isFatalEvent
                         additionalEnvelopeItems:
                             (NSArray<SentryEnvelopeItem *> *)additionalEnvelopeItems;

- (SENTRY_SWIFT_MIGRATION_ID(
    SentryId))sendEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
                  withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
     alwaysAttachStacktrace:(BOOL)alwaysAttachStacktrace
               isFatalEvent:(BOOL)isFatalEvent
    additionalEnvelopeItems:(NSArray<SentryEnvelopeItem *> *)additionalEnvelopeItems
                       hint:(SentryHint *)hint;

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))sendEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
                                     withSession:(nullable SentrySession *)session
                                       withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope;

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))sendEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
                                     withSession:(nullable SentrySession *)session
                                       withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                                            hint:(SentryHint *)hint;

@end

@interface SentryClientInternal (SessionsAndCrashes)

- (SENTRY_SWIFT_MIGRATION_ID(
    SentryId))captureFatalEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
                      withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
    NS_SWIFT_NAME(captureFatalEvent(_:with:));
- (SENTRY_SWIFT_MIGRATION_ID(
    SentryId))captureFatalEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
                    withSession:(SentrySession *)session
                      withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
    NS_SWIFT_NAME(captureFatalEvent(_:with:with:));

- (void)saveCrashTransaction:(SENTRY_SWIFT_MIGRATION_ID(SentryTransaction))transaction
                   withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
    NS_SWIFT_NAME(saveCrashTransaction(transaction:scope:));

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))
    captureEventIncrementingSessionErrorCount:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
                                    withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
    NS_SWIFT_NAME(captureEventIncrementingSessionErrorCount(_:with:));

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))
    captureEventIncrementingSessionErrorCount:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
                                    withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                                         hint:(SentryHint *)hint;

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))
    captureEventIncrementingSessionErrorCount:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
                                    withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                       alwaysAttachStacktrace:(BOOL)alwaysAttachStacktrace
                                         hint:(SentryHint *)hint;

- (void)captureSession:(SentrySession *)session NS_SWIFT_NAME(capture(session:));

@end

NS_ASSUME_NONNULL_END
