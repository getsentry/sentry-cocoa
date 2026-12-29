#import "SentryDefines.h"
#import "SentryHub+SwiftPrivate.h"
#import "SentryHub.h"

@class SentryClientInternal;
@class SentryEnvelopeItem;
@class SentryTransaction;
@class SentryDispatchQueueWrapper;
@class SentrySession;
@class SentryTracer;
@class SentryTracerConfiguration;
@class SentryReplayEvent;
@class SentryReplayRecording;
@class SentryScope;
@protocol SentryIntegrationProtocol;
@protocol SentrySessionListener;

NS_ASSUME_NONNULL_BEGIN

@interface SentryHubInternal ()

@property (nullable, nonatomic, strong) SentrySession *session;

@property (nonatomic, strong) NSMutableArray<id<SentryIntegrationProtocol>> *installedIntegrations;

@property (nonatomic, readonly, strong) NSObject *_swiftLogger;

/**
 * Every integration starts with "Sentry" and ends with "Integration". To keep the payload of the
 * event small we remove both.
 */
- (NSArray<NSString *> *)trimmedInstalledIntegrationNames;

- (void)addInstalledIntegration:(SENTRY_SWIFT_MIGRATION_ID(
                                    id<SentryIntegrationProtocol>))integration
                           name:(NSString *)name;
- (void)removeAllIntegrations;

- (SentryClientInternal *_Nullable)client;

- (void)captureFatalEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event;

- (void)captureFatalEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
                withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
    NS_SWIFT_NAME(captureFatalEvent(_:with:));
/**
 * Captures a fatal event and returns its ID, or @c SentryId.empty when no event was accepted.
 */
- (SENTRY_SWIFT_MIGRATION_ID(
    SentryId))captureFatalEventWithResult:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
                                withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
          preserveCrashedSessionOnFailure:(BOOL)preserveCrashedSessionOnFailure
    NS_SWIFT_NAME(captureFatalEvent(_:scope:preserveCrashedSessionOnFailure:));

/**
 * Captures a fatal event with the crashed session the caller kept for it, or without a session
 * when there is none, and returns its ID, or @c SentryId.empty when no event was accepted. The
 * crashed session stored for the previous run stays where it is, for the fatal event of that run.
 */
- (SENTRY_SWIFT_MIGRATION_ID(SentryId))
    captureFatalEventWithResult:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
                      withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                 crashedSession:(SENTRY_SWIFT_MIGRATION_ID(SentrySession)_Nullable)crashedSession
    NS_SWIFT_NAME(captureFatalEvent(_:scope:crashedSession:));

/**
 * Returns YES when a fatal-event capture was accepted or intentionally discarded. Returns NO when
 * the snapshotted client became unavailable, making the capture retryable.
 */
- (BOOL)isFatalEventCaptureResultTerminal:(SENTRY_SWIFT_MIGRATION_ID(SentryId))eventId
                                   client:(SentryClientInternal *)client;

- (void)closeCachedSessionWithTimestamp:(NSDate *_Nullable)timestamp;

- (SentryTracer *)startTransactionWithContext:(SENTRY_SWIFT_MIGRATION_ID(
                                                  SentryTransactionContext))transactionContext
                                  bindToScope:(BOOL)bindToScope
                        customSamplingContext:(NSDictionary<NSString *, id> *)customSamplingContext
                                configuration:(SENTRY_SWIFT_MIGRATION_ID(
                                                  SentryTracerConfiguration))configuration
    NS_SWIFT_NAME(startTransaction(with:bindToScope:customSamplingContext:configuration:));

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
                                          withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                            additionalEnvelopeItems:
                                (NSArray<SentryEnvelopeItem *> *)additionalEnvelopeItems
    NS_SWIFT_NAME(capture(event:scope:additionalEnvelopeItems:));

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureErrorEvent:
    (SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event NS_SWIFT_NAME(captureErrorEvent(event:));

- (SENTRY_SWIFT_MIGRATION_ID(
    SentryId))captureErrorEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
                       withHint:(SENTRY_SWIFT_MIGRATION_ID(SentryHint)_Nullable)hint;

- (void)addBreadcrumb:(SENTRY_SWIFT_MIGRATION_ID(SentryBreadcrumb))crumb
             withHint:(SENTRY_SWIFT_MIGRATION_ID(SentryHint)_Nullable)hint
    NS_SWIFT_NAME(add(_:withHint:));

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureError:(NSError *)error
                                          withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                                   attachAllThreads:(nullable NSNumber *)attachAllThreads
    NS_SWIFT_NAME(captureError(_:with:attachAllThreads:));

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureException:(NSException *)exception
                                              withScope:(SENTRY_SWIFT_MIGRATION_ID(
                                                            SentryScope))scope
                                       attachAllThreads:(nullable NSNumber *)attachAllThreads
    NS_SWIFT_NAME(capture(_:with:attachAllThreads:));

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureMessage:(NSString *)message
                                            withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                                     attachAllThreads:(nullable NSNumber *)attachAllThreads
    NS_SWIFT_NAME(captureMessage(_:with:attachAllThreads:));

- (void)captureTransaction:(SENTRY_SWIFT_MIGRATION_ID(SentryTransaction))transaction
                 withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
    NS_SWIFT_NAME(capture(_:with:));

- (void)captureTransaction:(SentryTransaction *)transaction
                  withScope:(SentryScope *)scope
    additionalEnvelopeItems:(NSArray<SentryEnvelopeItem *> *)additionalEnvelopeItems;
- (void)saveCrashTransaction:(SENTRY_SWIFT_MIGRATION_ID(SentryTransaction))transaction
    NS_SWIFT_NAME(saveCrash(_:));

- (nullable SENTRY_SWIFT_MIGRATION_ID(
    id<SentryIntegrationProtocol>))getInstalledIntegration:(Class)integrationClass;
- (NSSet<NSString *> *)installedIntegrationNames;

#if SENTRY_TARGET_REPLAY_SUPPORTED
- (NSString *__nullable)getSessionReplayId;
#endif

@end

NS_ASSUME_NONNULL_END
