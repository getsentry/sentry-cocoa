#import "SentryClient+Private.h"
#import "SentryHub+Private.h"
#import "SentryInternalDefines.h"
#import "SentryInternalSerializable.h"
#import "SentryLogC.h"
#import "SentryProfilingConditionals.h"
#import "SentrySDK+Private.h"
#import "SentrySerialization.h"
#import "SentrySpanInternal+Private.h"
#import "SentrySwift.h"
#import "SentryTime.h"
#import "SentryTraceOrigin.h"
#import "SentryTracer.h"

NS_ASSUME_NONNULL_BEGIN

@interface SentryHubInternal () <SentryLoggerDelegate, SentrySessionDelegate>

@property (nullable, atomic, strong) SentryClientInternal *client;
@property (nullable, nonatomic, strong) SentryScope *scope;
@property (nonatomic) SentryDispatchQueueWrapper *dispatchQueue;
@property (nonatomic, strong) id<SentryCrashReporterState> activeCrashReporterState;
@property (nonatomic, strong) id<SentryScopeContextEnricher> scopeContextEnricher;
@property (nonatomic, strong) NSMutableSet<NSString *> *installedIntegrationNames;
@property (nonatomic) NSUInteger errorsBeforeSession;
@property (nonatomic, weak) id<SentrySessionListener> sessionListener;

- (instancetype)initWithClient:(nullable SentryClientInternal *)client
                      andScope:(nullable SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
      activeCrashReporterState:(id<SentryCrashReporterState>)activeCrashReporterState
          scopeContextEnricher:(id<SentryScopeContextEnricher>)scopeContextEnricher
              andDispatchQueue:(SentryDispatchQueueWrapper *)dispatchQueue;

- (nullable SentrySession *)updateSessionForDroppedEventNonTerminating:(BOOL)unhandled;

@end

@implementation SentryHubInternal {
    NSObject *_sessionLock;
    NSObject *_integrationsLock;
    NSCondition *_pendingTransactionCapturesCondition;
    NSUInteger _pendingTransactionCaptureCount;
}

- (instancetype)initWithClient:(nullable SentryClientInternal *)client
                      andScope:(nullable SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
{
    return [self initWithClient:client
                        andScope:scope
        activeCrashReporterState:SentryDependencyContainer.sharedInstance.activeCrashReporterState
            scopeContextEnricher:SentryDependencyContainer.sharedInstance.scopeContextEnricher
                andDispatchQueue:SentryDependencyContainer.sharedInstance.dispatchQueueWrapper];
}

/** Internal constructor for testing */
- (instancetype)initWithClient:(nullable SentryClientInternal *)client
                      andScope:(nullable SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
      activeCrashReporterState:(id<SentryCrashReporterState>)activeCrashReporterState
              andDispatchQueue:(SentryDispatchQueueWrapper *)dispatchQueue
{
    return [self initWithClient:client
                        andScope:scope
        activeCrashReporterState:activeCrashReporterState
            scopeContextEnricher:SentryDependencyContainer.sharedInstance.scopeContextEnricher
                andDispatchQueue:dispatchQueue];
}

- (instancetype)initWithClient:(nullable SentryClientInternal *)client
                      andScope:(nullable SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
      activeCrashReporterState:(id<SentryCrashReporterState>)activeCrashReporterState
          scopeContextEnricher:(id<SentryScopeContextEnricher>)scopeContextEnricher
              andDispatchQueue:(SentryDispatchQueueWrapper *)dispatchQueue
{
    if (self = [super init]) {
        _client = client;
        _scope = scope;
        _activeCrashReporterState = activeCrashReporterState;
        _scopeContextEnricher = scopeContextEnricher;
        _dispatchQueue = dispatchQueue;
        _sessionLock = [[NSObject alloc] init];
        _integrationsLock = [[NSObject alloc] init];
        _pendingTransactionCapturesCondition = [[NSCondition alloc] init];
        _pendingTransactionCaptureCount = 0;
        _installedIntegrations = [[NSMutableArray alloc] init];
        _installedIntegrationNames = [[NSMutableSet alloc] init];
        _errorsBeforeSession = 0;

        if (_client != nil) {
            _client.sessionDelegate = self;
        }

        if (_scope) {
            [_scopeContextEnricher enrichScope:SENTRY_UNWRAP_NULLABLE(SentryScope, _scope)];
        }

        __swiftLogger = [[SentryLogger alloc]
            initWithDelegate:self
                dateProvider:SentryDependencyContainer.sharedInstance.dateProvider];
    }

    return self;
}

- (void)startSession
{
    SentrySession *lastSession = nil;
    SentrySession *newSession = nil;
    SentryScope *scope = self.scope;
    SentryOptions *options = [self.client options];
    if (options == nil) {
        SENTRY_LOG_ERROR(@"Options of the client are nil. Not starting a session.");
        return;
    }
    if (options.releaseName == nil) {
        SENTRY_LOG_ERROR(
            @"Release name of the options of the client is nil. Not starting a session.");
        return;
    }
    NSString *releaseName = SENTRY_UNWRAP_NULLABLE(NSString, options.releaseName);

    @synchronized(_sessionLock) {
        if (_session != nil) {
            lastSession = _session;
        }

        NSString *distinctId =
            [SentryInstallation idWithCacheDirectoryPath:options.cacheDirectoryPath];

        SentrySession *session = [[SentrySession alloc] initWithReleaseName:releaseName
                                                                 distinctId:distinctId];
        _session = session;

        if (_errorsBeforeSession > 0 && options.enableAutoSessionTracking == YES) {
            session.errors = _errorsBeforeSession;
            _errorsBeforeSession = 0;
        }

        session.environment = options.environment;

        [scope applyToSession:session];

        [self storeCurrentSession:session];
        [self captureSession:session];
        newSession = session;
    }
    [lastSession endSessionNormallyWithTimestamp:[SentryDependencyContainer.sharedInstance
                                                         .dateProvider date]];
    [self captureSession:lastSession];

    [self notifySessionStarted:newSession];
}

- (void)endSession
{
    [self endSessionWithTimestamp:[SentryDependencyContainer.sharedInstance.dateProvider date]];
}

- (void)endSessionWithTimestamp:(NSDate *)timestamp
{
    SentrySession *currentSession = nil;
    @synchronized(_sessionLock) {
        currentSession = _session;
        _session = nil;
        _errorsBeforeSession = 0;
        [self deleteCurrentSession];
    }

    if (currentSession == nil) {
        SENTRY_LOG_DEBUG(@"No session to end with timestamp.");
        return;
    }
    [currentSession endSessionNormallyWithTimestamp:timestamp];
    [self captureSession:currentSession];

    [self notifySessionEnded:currentSession];
}

- (void)notifySessionStarted:(SentrySession *)session
{
    id<SentrySessionListener> listener = self.sessionListener;
    if (listener == nil) {
        return;
    }

    [self.dispatchQueue dispatchAsyncOnMainQueueIfNotMainThread:^{
        if (self.sessionListener == listener) {
            [listener sentrySessionStartedWithSession:session];
        }
    }];
}

- (void)notifySessionEnded:(SentrySession *)session
{
    id<SentrySessionListener> listener = self.sessionListener;
    if (listener == nil) {
        return;
    }

    [self.dispatchQueue dispatchAsyncOnMainQueueIfNotMainThread:^{
        if (self.sessionListener == listener) {
            [listener sentrySessionEndedWithSession:session];
        }
    }];
}

- (void)storeCurrentSession:(SentrySession *)session
{
    [[self.client fileManager] storeCurrentSession:session];
}

- (void)deleteCurrentSession
{
    [[self.client fileManager] deleteCurrentSession];
}

- (void)closeCachedSessionWithTimestamp:(nullable NSDate *)timestamp
{
    SentryFileManager *fileManager = [self.client fileManager];
    SentrySession *session = [fileManager readCurrentSession];
    if (session == nil) {
        SENTRY_LOG_DEBUG(@"No cached session to close.");
        return;
    }
    SENTRY_LOG_DEBUG(@"A cached session was found.");

    // Make sure there's a client bound.
    SentryClientInternal *client = self.client;
    if (client == nil) {
        SENTRY_LOG_DEBUG(@"No client bound.");
        return;
    }

    // The active crash integration handles the crashed session before auto session tracking.
    if (!self.activeCrashReporterState.crashedLastLaunch) {
        if (timestamp == nil) {
            SENTRY_LOG_DEBUG(@"No timestamp to close session was provided. Closing as abnormal. "
                             @"Using session's start time %@",
                session.started);
            timestamp = session.started;
            [session endSessionAbnormalWithTimestamp:SENTRY_UNWRAP_NULLABLE(NSDate, timestamp)];
        } else {
            SENTRY_LOG_DEBUG(@"Closing cached session normally.");
            [session endSessionNormallyWithTimestamp:SENTRY_UNWRAP_NULLABLE(NSDate, timestamp)];
        }
        [self deleteCurrentSession];
        [client captureSession:session];
    }
}

- (void)captureSession:(nullable SentrySession *)session
{
    if (session == nil) {
        return;
    }

    SentryClientInternal *client = self.client;
    SENTRY_LOG_DEBUG(@"Capturing session with status: %@",
        [self createSessionDebugString:SENTRY_UNWRAP_NULLABLE(SentrySession, session)]);
    [client captureSession:SENTRY_UNWRAP_NULLABLE(SentrySession, session)];
}

- (nullable SentrySession *)incrementSessionErrors
{
    SentrySession *sessionCopy = nil;
    @synchronized(_sessionLock) {
        if (_session != nil) {
            [_session incrementErrors];
            [self storeCurrentSession:SENTRY_UNWRAP_NULLABLE(SentrySession, _session)];
            sessionCopy = [_session copy];
        } else {
            _errorsBeforeSession++;
        }
    }

    return sessionCopy;
}

- (void)captureFatalEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))untypedEvent
{
    SentryEvent *event = untypedEvent;
    [self captureFatalEvent:event
                  withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope) _Nonnull)self.scope];
}

/**
 * We must send the crash and the event together to get proper numbers for release health
 * statistics. If multiple crash events are to be dispatched at the start of the SDK, there is
 * currently no way to know which one belongs to the crashed session, so we send the session with
 * the first crash event we receive.
 */
- (void)captureFatalEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))untypedEvent
                withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
{
    SentryEvent *event = untypedEvent;
    [self captureFatalEventWithResult:event withScope:scope preserveCrashedSessionOnFailure:NO];
}

- (SENTRY_SWIFT_MIGRATION_ID(
    SentryId))captureFatalEventWithResult:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))untypedEvent
                                withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
          preserveCrashedSessionOnFailure:(BOOL)preserveCrashedSessionOnFailure
{
    SentryEvent *event = untypedEvent;
    event.isFatalEvent = YES;

    SentryClientInternal *client = self.client;
    if (client == nil) {
        return SentryId.empty;
    }

    SentryFileManager *fileManager = [client fileManager];
    SentrySession *crashedSession = [fileManager readCrashedSession];

    // It can occur that there is no session yet because autoSessionTracking was just enabled or
    // users didn't start a manual session yet, and there is a previous crash on disk. In this case,
    // we just send the crash event.
    if (crashedSession != nil) {
        SentryId *eventId = [client captureFatalEvent:event
                                          withSession:crashedSession
                                            withScope:scope];
        if (!preserveCrashedSessionOnFailure ||
            [self isFatalEventCaptureResultTerminal:eventId client:client]) {
            [fileManager deleteCrashedSession];
        }
        return eventId;
    }

    return [client captureFatalEvent:event withScope:scope];
}

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))
    captureFatalEventWithResult:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))untypedEvent
                      withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                 crashedSession:(SENTRY_SWIFT_MIGRATION_ID(SentrySession)_Nullable)crashedSession
{
    SentryEvent *event = untypedEvent;
    event.isFatalEvent = YES;

    SentryClientInternal *client = self.client;
    if (client == nil) {
        return SentryId.empty;
    }

    if (crashedSession != nil) {
        return [client captureFatalEvent:event
                             withSession:(SentrySession *_Nonnull)crashedSession
                               withScope:scope];
    }
    return [client captureFatalEvent:event withScope:scope];
}

- (BOOL)isFatalEventCaptureResultTerminal:(SENTRY_SWIFT_MIGRATION_ID(SentryId))eventId
                                   client:(SentryClientInternal *)client
{
    if (![eventId isEqual:SentryId.empty]) {
        return YES;
    }

    return !client.isDisabled && self.client == client;
}

- (void)captureTransaction:(SENTRY_SWIFT_MIGRATION_ID(SentryTransaction))transaction
                 withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
{
    [self captureTransaction:(SentryTransaction *)transaction
                      withScope:scope
        additionalEnvelopeItems:@[]];
}

- (void)captureTransaction:(SentryTransaction *)transaction
                  withScope:(SentryScope *)scope
    additionalEnvelopeItems:(NSArray<SentryEnvelopeItem *> *)additionalEnvelopeItems
{
    SentrySampleDecision decision = ((SentryTracer *)transaction.trace).sampled;
    if (decision != kSentrySampleDecisionYes) {
        [self.client recordLostEvent:SentryDataCategoryTransaction
                              reason:SentryDiscardReasonSampleRate];
        [self.client recordLostEvent:SentryDataCategorySpan
                              reason:SentryDiscardReasonSampleRate
                            quantity:transaction.spans.count + 1];
        return;
    }

    // When a user calls finish on a transaction, which calls captureTransaction, the calling thread
    // here could be the main thread, which we only want to block as long as required. Therefore, we
    // capture the transaction on a background thread. We keep track of pending captures so that
    // flush and close can wait for them.
    [self pendingTransactionCaptureStarted];
    __weak SentryHubInternal *weakSelf = self;
    [self.dispatchQueue dispatchAsyncWithBlock:^{
        [weakSelf captureEvent:transaction
                          withScope:scope
            additionalEnvelopeItems:additionalEnvelopeItems];
        [weakSelf pendingTransactionCaptureFinished];
    }];
}

- (void)pendingTransactionCaptureStarted
{
    [_pendingTransactionCapturesCondition lock];
    _pendingTransactionCaptureCount += 1;
    [_pendingTransactionCapturesCondition unlock];
}

- (void)pendingTransactionCaptureFinished
{
    [_pendingTransactionCapturesCondition lock];
    if (_pendingTransactionCaptureCount > 0) {
        _pendingTransactionCaptureCount -= 1;
    }
    if (_pendingTransactionCaptureCount == 0) {
        [_pendingTransactionCapturesCondition broadcast];
    }
    [_pendingTransactionCapturesCondition unlock];
}

/**
 * Waits for transaction captures that are still pending on the background thread, so they reach
 * the transport before flushing.
 * @return The remaining timeout after waiting, or @c 0 if waiting timed out.
 */
- (NSTimeInterval)waitForPendingTransactionCaptures:(NSTimeInterval)timeout
{
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];

    [_pendingTransactionCapturesCondition lock];
    if (_pendingTransactionCaptureCount > 0) {
        SENTRY_LOG_DEBUG(@"Waiting for %lu pending transaction captures.",
            (unsigned long)_pendingTransactionCaptureCount);
    }
    // waitUntilDate can return early, so we check the count again until the deadline passes.
    while (_pendingTransactionCaptureCount > 0 &&
        [_pendingTransactionCapturesCondition waitUntilDate:deadline]) { }
    BOOL timedOut = _pendingTransactionCaptureCount > 0;
    [_pendingTransactionCapturesCondition unlock];

    if (timedOut) {
        SENTRY_LOG_WARN(@"Waiting for pending transaction captures timed out.");
        return 0.0;
    }
    return fmax(0.0, [deadline timeIntervalSinceNow]);
}

- (void)saveCrashTransaction:(SENTRY_SWIFT_MIGRATION_ID(SentryTransaction))transaction
{
    SentryTransaction *typedTransaction = (SentryTransaction *)transaction;
    SentrySampleDecision decision = ((SentryTracer *)typedTransaction.trace).sampled;

    if (decision != kSentrySampleDecisionYes) {
        // No need to update client reports when we're crashing cause they get lost anyways.
        return;
    }

    SentryClientInternal *client = self.client;
    if (client != nil) {
        [client saveCrashTransaction:transaction
                           withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope) _Nonnull)self.scope];
    }
}

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureEvent:(SENTRY_SWIFT_MIGRATION_ID(
                                                        SentryEvent))untypedEvent
{
    SentryEvent *event = untypedEvent;
    return [self captureEvent:event
                    withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope) _Nonnull)self.scope];
}

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureEvent:(SENTRY_SWIFT_MIGRATION_ID(
                                                        SentryEvent))untypedEvent
                                          withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
{
    SentryEvent *event = untypedEvent;
    return [self captureEvent:event withScope:scope additionalEnvelopeItems:@[]];
}

- (SENTRY_SWIFT_MIGRATION_ID(
    SentryId))captureEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))untypedEvent
                  withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
    additionalEnvelopeItems:(NSArray<SentryEnvelopeItem *> *)additionalEnvelopeItems
{
    SentryEvent *event = untypedEvent;
    SentryClientInternal *client = self.client;
    if (client != nil) {
        return [client captureEvent:event
                          withScope:scope
            additionalEnvelopeItems:additionalEnvelopeItems];
    }
    return SentryId.empty;
}

- (void)captureReplayEvent:(SentryReplayEvent *)replayEvent
           replayRecording:(SentryReplayRecording *)replayRecording
                     video:(NSURL *)videoURL
{
    [self.client captureReplayEvent:replayEvent
                    replayRecording:replayRecording
                              video:videoURL
                          withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope) _Nonnull)self.scope];
}

- (SENTRY_SWIFT_MIGRATION_ID(SentrySpan))startTransactionWithName:(NSString *)name
                                                        operation:(NSString *)operation
{
    return [self startTransactionWithContext:[[SentryTransactionContext alloc]
                                                 initWithName:name
                                                   nameSource:kSentryTransactionNameSourceCustom
                                                    operation:operation
                                                       origin:SentryTraceOriginManual]];
}

- (SENTRY_SWIFT_MIGRATION_ID(SentrySpan))startTransactionWithName:(NSString *)name
                                                        operation:(NSString *)operation
                                                      bindToScope:(BOOL)bindToScope
{
    return [self startTransactionWithContext:[[SentryTransactionContext alloc]
                                                 initWithName:name
                                                   nameSource:kSentryTransactionNameSourceCustom
                                                    operation:operation
                                                       origin:SentryTraceOriginManual]
                                 bindToScope:bindToScope];
}

- (SENTRY_SWIFT_MIGRATION_ID(SentrySpan))startTransactionWithContext:
    (SENTRY_SWIFT_MIGRATION_ID(SentryTransactionContext))transactionContext
{
    return [self startTransactionWithContext:transactionContext customSamplingContext:@{ }];
}

- (SENTRY_SWIFT_MIGRATION_ID(SentrySpan))startTransactionWithContext:
                                             (SENTRY_SWIFT_MIGRATION_ID(
                                                 SentryTransactionContext))transactionContext
                                                         bindToScope:(BOOL)bindToScope
{
    return [self startTransactionWithContext:transactionContext
                                 bindToScope:bindToScope
                       customSamplingContext:@{ }];
}

- (SENTRY_SWIFT_MIGRATION_ID(
    SentrySpan))startTransactionWithContext:
                    (SENTRY_SWIFT_MIGRATION_ID(SentryTransactionContext))transactionContext
                      customSamplingContext:(NSDictionary<NSString *, id> *)customSamplingContext
{
    return [self startTransactionWithContext:transactionContext
                                 bindToScope:NO
                       customSamplingContext:customSamplingContext];
}

- (SENTRY_SWIFT_MIGRATION_ID(
    SentrySpan))startTransactionWithContext:
                    (SENTRY_SWIFT_MIGRATION_ID(SentryTransactionContext))transactionContext
                                bindToScope:(BOOL)bindToScope
                      customSamplingContext:(NSDictionary<NSString *, id> *)customSamplingContext
{
    return [self startTransactionWithContext:transactionContext
                                 bindToScope:bindToScope
                       customSamplingContext:customSamplingContext
                               configuration:[SentryTracerConfiguration defaultConfiguration]];
}

- (SentryTransactionContext *)transactionContext:(SentryTransactionContext *)context
                                     withSampled:(SentrySampleDecision)sampleDecision
                                      sampleRate:(NSNumber *_Nullable)sampleRate
                                      sampleRand:(NSNumber *_Nullable)sampleRand
{
    return [[SentryTransactionContext alloc] initWithName:context.name
                                               nameSource:context.nameSource
                                                operation:context.operation
                                                   origin:context.origin
                                                  traceId:context.traceId
                                                   spanId:context.spanId
                                             parentSpanId:context.parentSpanId
                                                  sampled:sampleDecision
                                            parentSampled:context.parentSampled
                                               sampleRate:sampleRate
                                         parentSampleRate:context.parentSampleRate
                                               sampleRand:sampleRand
                                         parentSampleRand:context.parentSampleRand];
}

- (SentryTracer *)startTransactionWithContext:(SENTRY_SWIFT_MIGRATION_ID(
                                                  SentryTransactionContext))transactionContext
                                  bindToScope:(BOOL)bindToScope
                        customSamplingContext:(NSDictionary<NSString *, id> *)customSamplingContext
                                configuration:(SentryTracerConfiguration *)configuration
{
    SentryTransactionContext *context = transactionContext;
    SentrySamplingContext *samplingContext =
        [[SentrySamplingContext alloc] initWithTransactionContext:context
                                            customSamplingContext:customSamplingContext];

    SentrySamplerDecision *tracesSamplerDecision = [SentrySampling sampleTrace:samplingContext
                                                                       options:self.client.options];
    context = [self transactionContext:context
                           withSampled:tracesSamplerDecision.decision
                            sampleRate:tracesSamplerDecision.sampleRate
                            sampleRand:tracesSamplerDecision.sampleRand];

    SentryTracer *tracer = [[SentryTracer alloc] initWithTransactionContext:context
                                                                        hub:self
                                                              configuration:configuration];

    if (bindToScope)
        self.scope.span = tracer;

    return tracer;
}

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureMessage:(NSString *)message
{
    return [self captureMessage:message
                      withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope) _Nonnull)self.scope];
}

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureMessage:(NSString *)message
                                            withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
{
    SentryClientInternal *client = self.client;
    if (client != nil) {
        return [client captureMessage:message withScope:scope];
    }
    return SentryId.empty;
}

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureMessage:(NSString *)message
                                            withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                                     attachAllThreads:(NSNumber *_Nullable)attachAllThreads
{
    SentryClientInternal *client = self.client;
    if (client != nil) {
        return [client captureMessage:message withScope:scope attachAllThreads:attachAllThreads];
    }
    return SentryId.empty;
}

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureError:(NSError *)error
{
    return [self captureError:error
                    withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope) _Nonnull)self.scope];
}

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureError:(NSError *)error
                                          withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
{
    SentryClientInternal *client = self.client;

    if (client != nil) {
        return [client captureError:error withScope:scope];
    }
    return SentryId.empty;
}

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureError:(NSError *)error
                                          withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                                   attachAllThreads:(NSNumber *_Nullable)attachAllThreads
{
    SentryClientInternal *client = self.client;
    if (client != nil) {
        return [client captureError:error withScope:scope attachAllThreads:attachAllThreads];
    }
    return SentryId.empty;
}

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureException:(NSException *)exception
{
    return [self captureException:exception
                        withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope) _Nonnull)self.scope];
}

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureException:(NSException *)exception
                                              withScope:
                                                  (SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
{
    SentryClientInternal *client = self.client;

    if (client != nil) {
        return [client captureException:exception withScope:scope];
    }
    return SentryId.empty;
}

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureException:(NSException *)exception
                                              withScope:(SENTRY_SWIFT_MIGRATION_ID(
                                                            SentryScope))scope
                                       attachAllThreads:(NSNumber *_Nullable)attachAllThreads
{
    SentryClientInternal *client = self.client;
    if (client != nil) {
        return [client captureException:exception
                              withScope:scope
                       attachAllThreads:attachAllThreads];
    }
    return SentryId.empty;
}

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureEvent:(SENTRY_SWIFT_MIGRATION_ID(
                                                        SentryEvent))untypedEvent
                                          withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                                               hint:(SENTRY_SWIFT_MIGRATION_ID(SentryHint))hint
{
    SentryEvent *event = untypedEvent;
    SentryClientInternal *client = self.client;
    if (client != nil) {
        return [client captureEvent:event withScope:scope hint:hint];
    }
    return SentryId.empty;
}

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureError:(NSError *)error
                                          withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                                               hint:(SENTRY_SWIFT_MIGRATION_ID(SentryHint))hint
{
    SentryClientInternal *client = self.client;
    if (client != nil) {
        return [client captureError:error withScope:scope hint:hint];
    }
    return SentryId.empty;
}

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureException:(NSException *)exception
                                              withScope:(SENTRY_SWIFT_MIGRATION_ID(
                                                            SentryScope))scope
                                                   hint:(SENTRY_SWIFT_MIGRATION_ID(SentryHint))hint
{
    SentryClientInternal *client = self.client;
    if (client != nil) {
        return [client captureException:exception withScope:scope hint:hint];
    }
    return SentryId.empty;
}

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureMessage:(NSString *)message
                                            withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                                                 hint:(SENTRY_SWIFT_MIGRATION_ID(SentryHint))hint
{
    SentryClientInternal *client = self.client;
    if (client != nil) {
        return [client captureMessage:message withScope:scope hint:hint];
    }
    return SentryId.empty;
}

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureErrorEvent:(SENTRY_SWIFT_MIGRATION_ID(
                                                             SentryEvent))untypedEvent
{
    SentryEvent *event = untypedEvent;
    SentryScope *scope = self.scope;
    SentryClientInternal *client = self.client;

    if (client != nil) {
        return [client captureEventIncrementingSessionErrorCount:event withScope:scope];
    }
    return SentryId.empty;
}

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureErrorEvent:(SENTRY_SWIFT_MIGRATION_ID(
                                                             SentryEvent))untypedEvent
                                                withHint:(id _Nullable)hint
{
    SentryEvent *event = untypedEvent;
    SentryScope *scope = self.scope;
    SentryClientInternal *client = self.client;

    if (client != nil) {
        SentryHint *resolvedHint = hint ?: [[SentryHint alloc] init];
        return [client captureEventIncrementingSessionErrorCount:event
                                                       withScope:scope
                                                            hint:resolvedHint];
    }
    return SentryId.empty;
}

- (void)captureFeedback:(SentryFeedback *)feedback
{
    [self captureSerializedFeedback:[feedback serialize]
                        withEventId:feedback.eventId.sentryIdString
                        attachments:[feedback attachmentsForEnvelope]];
}

- (void)captureSerializedFeedback:(NSDictionary *)serializedFeedback
                      withEventId:(NSString *)feedbackEventId
                      attachments:(NSArray<SENTRY_SWIFT_MIGRATION_ID(SentryAttachment)> *)
                                      feedbackAttachments
{
    [self captureSerializedFeedback:serializedFeedback
                        withEventId:feedbackEventId
                        attachments:feedbackAttachments
                              scope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope) _Nonnull)self.scope];
}

- (void)captureSerializedFeedback:(NSDictionary *)serializedFeedback
                      withEventId:(NSString *)feedbackEventId
                      attachments:(NSArray<SENTRY_SWIFT_MIGRATION_ID(SentryAttachment)> *)
                                      feedbackAttachments
                            scope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
{
    SentryClientInternal *client = self.client;
    if (client != nil) {
#if SENTRY_TARGET_REPLAY_SUPPORTED
        if (!client.isDisabled && serializedFeedback[@"replay_id"] == nil) {
            SentrySessionReplayIntegration *replayIntegration
                = (SentrySessionReplayIntegration *)[self
                    getInstalledIntegration:SentrySessionReplayIntegration.class];
            SentryId *replayId = [replayIntegration captureReplayForFeedback];
            if (replayId != nil) {
                NSMutableDictionary *feedbackWithReplay = [serializedFeedback mutableCopy];
                feedbackWithReplay[@"replay_id"] = replayId.sentryIdString;
                serializedFeedback = feedbackWithReplay;
            }
        }
#endif
        [client captureSerializedFeedback:serializedFeedback
                              withEventId:feedbackEventId
                              attachments:feedbackAttachments
                                    scope:scope];
    }
}

- (void)addBreadcrumb:(SENTRY_SWIFT_MIGRATION_ID(SentryBreadcrumb))crumb
{
    [self addBreadcrumb:crumb withHint:nil];
}

- (void)addBreadcrumb:(SENTRY_SWIFT_MIGRATION_ID(SentryBreadcrumb))crumb withHint:(id _Nullable)hint
{
    SentryOptions *options = [[self client] options];
    if (options.maxBreadcrumbs < 1) {
        return;
    }
    SentryBreadcrumb *typedCrumb = crumb;
    SentryBreadcrumb *_Nullable nullableCrumb = typedCrumb;
    SentryBeforeBreadcrumbCallback callback = [options beforeBreadcrumb];
    if (callback != nil) {
        SentryHint *resolvedHint = hint ?: [[SentryHint alloc] init];
        nullableCrumb = callback(typedCrumb, resolvedHint);
    }
    if (nullableCrumb == nil) {
        SENTRY_LOG_DEBUG(@"Discarded Breadcrumb in `beforeBreadcrumb`");
        return;
    }
    [self.scope addBreadcrumb:SENTRY_UNWRAP_NULLABLE(SentryBreadcrumb, nullableCrumb)];
}

- (nullable SentryClientInternal *)getClient
{
    return self.client;
}

- (void)bindClient:(nullable SentryClientInternal *)client
{
    self.client.sessionDelegate = nil;

    self.client = client;

    if (client != nil) {
        client.sessionDelegate = self;
    }
}

- (SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
{
    @synchronized(self) {
        if (_scope == nil) {
            SentryClientInternal *client = self.client;
            if (client != nil) {
                _scope =
                    [[SentryScope alloc] initWithMaxBreadcrumbs:client.options.maxBreadcrumbs
                                                maxFeatureFlags:client.options.maxFeatureFlags];
            } else {
                _scope = [[SentryScope alloc] init];
            }

            [_scopeContextEnricher enrichScope:SENTRY_UNWRAP_NULLABLE(SentryScope, _scope)];
        }
        return SENTRY_UNWRAP_NULLABLE(SentryScope, _scope);
    }
}

- (void)configureScope:(void (^)(SENTRY_SWIFT_MIGRATION_ID(SentryScope)scope))callback
{
    SentryScope *scope = self.scope;
    SentryClientInternal *client = _client;
    if (client != nil && scope != nil) {
        callback(scope);
    }
}

/**
 * Checks if a specific Integration (@c integrationClass) has been installed.
 * @return @c YES if instance of @c integrationClass exists within
 * @c SentryHub.installedIntegrations .
 */
- (BOOL)isIntegrationInstalled:(Class)integrationClass
{
    @synchronized(_integrationsLock) {
        for (id<SentryIntegrationProtocol> item in _installedIntegrations) {
            if ([item isKindOfClass:integrationClass]) {
                return YES;
            }
        }
        return NO;
    }
}

- (nullable id<SentryIntegrationProtocol>)getInstalledIntegration:(Class)integrationClass
{
    @synchronized(_integrationsLock) {
        for (id<SentryIntegrationProtocol> item in _installedIntegrations) {
            if ([item isKindOfClass:integrationClass]) {
                return item;
            }
        }
        return nil;
    }
}

- (BOOL)hasIntegration:(NSString *)integrationName
{
    // installedIntegrations and installedIntegrationNames share the same lock.
    // Instead of creating an extra lock object, we use _installedIntegrations.
    @synchronized(_integrationsLock) {
        return [_installedIntegrationNames containsObject:integrationName];
    }
}

- (void)addInstalledIntegration:(id<SentryIntegrationProtocol>)integration name:(NSString *)name
{
    @synchronized(_integrationsLock) {
        [_installedIntegrations addObject:integration];
        [_installedIntegrationNames addObject:name];
    }
    SENTRY_LOG_DEBUG(@"Integration installed: %@", name);
}

- (void)removeAllIntegrations
{
    for (NSObject<SentryIntegrationProtocol> *integration in self.installedIntegrations) {
        if ([integration respondsToSelector:@selector(uninstall)]) {
            [integration uninstall];
        }
    }
    @synchronized(_integrationsLock) {
        [_installedIntegrations removeAllObjects];
        [_installedIntegrationNames removeAllObjects];
    }
}

- (NSArray<id<SentryIntegrationProtocol>> *)installedIntegrations
{
    @synchronized(_integrationsLock) {
        return _installedIntegrations.copy;
    }
}

- (NSSet<NSString *> *)installedIntegrationNames
{
    @synchronized(_integrationsLock) {
        return _installedIntegrationNames.copy;
    }
}

- (void)setUser:(nullable SENTRY_SWIFT_MIGRATION_ID(SentryUser))untypedUser
{
    SentryUser *user = untypedUser;
    SentryScope *scope = self.scope;
    if (scope != nil) {
        [scope setUser:user];
    }
}

/**
 * Needed by hybrid SDKs as react-native to synchronously store an envelope to disk.
 */
- (void)storeEnvelope:(id)envelope
{
    SentryClientInternal *client = self.client;
    if (client == nil) {
        return;
    }

    // Envelopes are stored only when crash occurs. We should not start a new session when
    // the app is about to crash.
    [client storeEnvelope:[self updateSessionState:envelope startNewSession:NO]];
}

- (void)captureEnvelope:(id)envelope
{
    SentryClientInternal *client = self.client;
    if (client == nil) {
        return;
    }

    // If captured envelope contains not handled errors, these are not going to crash the app and
    // we should create new session.
    [client captureEnvelope:[self updateSessionState:envelope startNewSession:YES]];
}

/**
 * Needed by hybrid SDKs such as Flutter, where an unhandled exception doesn't terminate the
 * process. Instead of ending the session as crashed, this keeps the session running and marks it,
 * so it ends as unhandled.
 *
 * Session side effects are the same as -updateSessionForDroppedEventNonTerminating:;
 * this method also sends the envelope.
 */
- (void)captureNonTerminatingEnvelope:(id)envelope
{
    SentryClientInternal *client = self.client;
    if (client == nil) {
        return;
    }

    [client captureEnvelope:[self updateSessionStateForNonTerminatingEnvelope:envelope]];
}

- (SentryEnvelope *)updateSessionStateForNonTerminatingEnvelope:(SentryEnvelope *)envelope
{
    BOOL handled = YES;
    if (![self envelopeContainsEventWithErrorOrHigher:envelope.items wasHandled:&handled]) {
        return envelope;
    }

    SentrySession *currentSession = [self updateSessionForDroppedEventNonTerminating:!handled];
    if (currentSession == nil) {
        return envelope;
    }

    // The session stays open, so it's sent as an intermediate update with the incremented error
    // count. It's sent again with its terminal status when it ends.
    NSMutableArray<SentryEnvelopeItem *> *itemsToSend =
        [[NSMutableArray alloc] initWithArray:envelope.items];
    [itemsToSend addObject:[[SentryEnvelopeItem alloc] initWithSession:currentSession]];
    return [[SentryEnvelope alloc] initWithHeader:envelope.header items:itemsToSend];
}

/**
 * Updates the current session for a non-terminating hybrid error.
 * Does not capture an envelope. Hybrid SDKs should call this when an error is dropped by sampling.
 */
- (nullable SentrySession *)updateSessionForDroppedEventNonTerminating:(BOOL)unhandled
{
    SentrySession *currentSession;
    @synchronized(_sessionLock) {
        // Marking before incrementing, because incrementing persists the session.
        if (unhandled) {
            [_session markPendingUnhandled];
        }
        currentSession = [self incrementSessionErrors];
        if (currentSession != nil) {
            SENTRY_LOG_DEBUG(@"Updating session for non-terminating event: %@",
                [self createSessionDebugString:currentSession]);
        }
    }
    return currentSession;
}

- (SentryEnvelope *)updateSessionState:(SentryEnvelope *)envelope
                       startNewSession:(BOOL)startNewSession
{
    BOOL handled = YES;
    if ([self envelopeContainsEventWithErrorOrHigher:envelope.items wasHandled:&handled]) {
        SentrySession *currentSession;
        @synchronized(_sessionLock) {
            currentSession = handled ? [self incrementSessionErrors] : [_session copy];
            if (currentSession == nil) {
                return envelope;
            }
            if (!handled) {
                [currentSession
                    endSessionCrashedWithTimestamp:[SentryDependencyContainer.sharedInstance
                                                           .dateProvider date]];
                SENTRY_LOG_DEBUG(@"Ending session with status: %@",
                    [self createSessionDebugString:currentSession]);
                if (startNewSession) {
                    // Setting _session to nil so startSession doesn't capture it again
                    _session = nil;
                    [self startSession];
                }
            }
        }

        // Create a new envelope with the session update
        NSMutableArray<SentryEnvelopeItem *> *itemsToSend =
            [[NSMutableArray alloc] initWithArray:envelope.items];
        [itemsToSend addObject:[[SentryEnvelopeItem alloc] initWithSession:currentSession]];
        return [[SentryEnvelope alloc] initWithHeader:envelope.header items:itemsToSend];
    }
    return envelope;
}

- (BOOL)envelopeContainsEventWithErrorOrHigher:(NSArray<SentryEnvelopeItem *> *)items
                                    wasHandled:(BOOL *)handled;
{
    for (SentryEnvelopeItem *item in items) {
        if ([item.type isEqualToString:SentryEnvelopeItemTypes.event]) {
            if (!item.data) {
                return NO;
            }
            // If there is no level the default is error
            NSDictionary *_Nullable nullableEventJson = [SentrySerialization
                deserializeDictionaryFromJsonData:SENTRY_UNWRAP_NULLABLE(NSData, item.data)];
            if (nullableEventJson == nil) {
                return NO;
            }
            NSDictionary *_Nonnull eventJson
                = SENTRY_UNWRAP_NULLABLE(NSDictionary, nullableEventJson);

            SentryLevel level = [SentryLevelHelper levelForName:eventJson[@"level"]];
            if (level >= kSentryLevelError) {
                *handled = [self eventContainsOnlyHandledErrors:eventJson];
                return YES;
            }
        }
    }
    return NO;
}

- (BOOL)eventContainsOnlyHandledErrors:(NSDictionary *)eventDictionary
{
    NSArray *exceptions = eventDictionary[@"exception"][@"values"];
    for (NSDictionary *exception in exceptions) {
        NSDictionary *mechanism = exception[@"mechanism"];
        NSNumber *handled = mechanism[@"handled"];

        if (handled != nil && [handled boolValue] == NO) {
            return NO;
        }
    }
    return YES;
}

- (void)reportFullyDisplayed
{
#if SENTRY_HAS_UIKIT
    [[SentryDependencyContainer.sharedInstance uiViewControllerPerformanceTracker]
        reportFullyDisplayed];
#endif // SENTRY_HAS_UIKIT
}

- (NSString *)createSessionDebugString:(SentrySession *)session
{
    if (session == nil) {
        return @"Session is nil.";
    }

    NSData *sessionData = [NSJSONSerialization dataWithJSONObject:[session serialize]
                                                          options:0
                                                            error:nil];
    return [[NSString alloc] initWithData:sessionData encoding:NSUTF8StringEncoding]
        ?: @"Failed to encode session";
}

- (void)flush:(NSTimeInterval)timeout
{
    SentryClientInternal *client = self.client;
    if (client == nil) {
        return;
    }

    // The time spent waiting for pending transaction captures counts against the timeout.
    NSTimeInterval remainingTimeout = [self waitForPendingTransactionCaptures:timeout];
    [client flush:remainingTimeout];
}

- (void)close
{
    SentryClientInternal *client = self.client;
    if (client != nil) {
        // A closed client doesn't capture anymore, so we wait for pending transaction captures
        // first. The time spent waiting counts against the shutdownTimeInterval.
        NSTimeInterval remainingTimeout =
            [self waitForPendingTransactionCaptures:client.options.shutdownTimeInterval];
        [client closeWithTimeout:remainingTimeout];
    }
    SENTRY_LOG_DEBUG(@"Closed the Hub.");
}

- (void)registerSessionListener:(id<SentrySessionListener>)listener
{
    _sessionListener = listener;
}

- (void)unregisterSessionListener:(id<SentrySessionListener>)listener
{
    if (_sessionListener == listener) {
        _sessionListener = nil;
    }
}

// SentryLoggerDelegate

- (void)captureLog:(SentryLog *)log
{
    SentryClientInternal *client = self.client;
    if (client == nil) {
        SENTRY_LOG_WARN(@"No client configured. Dropping log.");
        return;
    }
#if SENTRY_TARGET_REPLAY_SUPPORTED
    NSString *scopeReplayId = self.scope.replayId;
    if (scopeReplayId != nil) {
        // Session mode: use scope replay ID
        [log setAttribute:[[SentryAttribute alloc] initWithString:scopeReplayId]
                   forKey:@"sentry.replay_id"];
    } else {
        // Buffer mode: check if hub has a session replay ID
        NSString *sessionReplayId = [self getSessionReplayId];
        if (sessionReplayId != nil) {
            [log setAttribute:[[SentryAttribute alloc] initWithString:sessionReplayId]
                       forKey:@"sentry.replay_id"];
            [log setAttribute:[[SentryAttribute alloc] initWithBoolean:YES]
                       forKey:@"sentry._internal.replay_is_buffering"];
        }
    }
#endif
    [client _swiftCaptureLog:log
                   withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope) _Nonnull)self.scope];
}

#pragma mark - Protected

- (NSArray<NSString *> *)trimmedInstalledIntegrationNames
{
    NSMutableArray<NSString *> *integrations = [NSMutableArray<NSString *> array];
    for (NSString *integration in SentrySDKInternal.currentHub.installedIntegrationNames) {
        // Every integration starts with "Sentry" and ends with "Integration". To keep the
        // payload of the event small we remove both.
        NSString *withoutSentry = [integration stringByReplacingOccurrencesOfString:@"Sentry"
                                                                         withString:@""];
        NSString *trimmed = [withoutSentry stringByReplacingOccurrencesOfString:@"Integration"
                                                                     withString:@""];
        [integrations addObject:trimmed];
    }
    return integrations;
}

#if SENTRY_TARGET_REPLAY_SUPPORTED
- (NSString *__nullable)getSessionReplayId
{
    SentrySessionReplayIntegration *integration = (SentrySessionReplayIntegration *)[self
        getInstalledIntegration:[SentrySessionReplayIntegration class]];
    if (integration == nil || integration.sessionReplay == nil) {
        return nil;
    }
    SentryId *replayId = integration.sessionReplay.sessionReplayId;
    if (replayId == nil) {
        return nil;
    }
    return replayId.sentryIdString;
}
#endif

@end

NS_ASSUME_NONNULL_END
