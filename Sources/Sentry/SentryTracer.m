#import "SentryClient.h"
#import "SentryDeprecated+Private.h"
#import "SentryHub+Private.h"
#import "SentryInternalCDefines.h"
#import "SentryInternalDefines.h"
#import "SentryLogC.h"
#import "SentryNoOpSpan.h"
#import "SentryProfilingConditionals.h"
#import "SentrySDK+Private.h"
#import "SentrySanitizerUtils.h"
#import "SentrySpanContext+Private.h"
#import "SentrySpanContext.h"
#import "SentrySpanDataKey.h"
#import "SentrySpanId.h"
#import "SentrySpanInternal+Private.h"
#import "SentrySpanInternal.h"
#import "SentrySwift.h"
#if !SDK_V10
#    import "SentrySerializable.h"
#endif // !SDK_V10
#import "SentryTime.h"
#import "SentryTracer+Private.h"
#import <NSMutableDictionary+Sentry.h>

#if SENTRY_TARGET_PROFILING_SUPPORTED
#    import "SentryProfiledTracerConcurrency.h"
#    import "SentryProfilerConfigurationBridge.h"
#    import "SentryProfilerDeliveryBridge.h"
#    import "SentryProfilingSwiftHelpers.h"
#endif // SENTRY_TARGET_PROFILING_SUPPORTED

#if SENTRY_HAS_UIKIT
#    import "SentryAppStartMeasurement+Private.h"
#    import "SentryAppStartMeasurementProvider.h"
#endif // SENTRY_HAS_UIKIT

NS_ASSUME_NONNULL_BEGIN

static const void *spanTimestampObserver = &spanTimestampObserver;

static const NSTimeInterval SENTRY_AUTO_TRANSACTION_DEADLINE = 30.0;

@interface SentryTracer ()

@property (nonatomic) uint64_t startSystemTime;
@property (nonatomic) SentrySpanStatus finishStatus;
/** This property is different from @c isFinished. While @c isFinished states if the tracer is
 * actually finished, this property tells you if finish was called on the tracer. Calling
 * @c -[finish] doesn't necessarily lead to finishing the tracer, because it could still wait for
 * child spans to finish if @c waitForChildren is @c YES . */
@property (nonatomic) BOOL wasFinishCalled;
@property (nonnull, strong) SentryTracerConfiguration *configuration;
@property (nonatomic, strong) SentryDispatchQueueWrapper *dispatchQueue;
@property (nonatomic, strong) SentryDebugImageProvider *debugImageProvider;

#if SENTRY_TARGET_PROFILING_SUPPORTED
@property (nonatomic) BOOL isProfiling;
#endif // SENTRY_TARGET_PROFILING_SUPPORTED

@end

@implementation SentryTracer {
    /** Whether the tracer should wait for child spans to finish before finishing itself. */
    SentryTraceContext *_traceContext;

#if SENTRY_HAS_UIKIT
    SentryAppStartMeasurement *appStartMeasurement;
#endif // SENTRY_HAS_UIKIT
    NSMutableDictionary<NSString *, SentryMeasurementValue *> *_measurements;
    NSObject *_dispatchTimeoutLock;
    dispatch_block_t _idleTimeoutBlock;
    dispatch_block_t _deadlineTimeoutBlock;
    NSMutableArray<id<SentrySpan>> *_children;
    BOOL _startTimeChanged;

#if SENTRY_HAS_UIKIT
    NSUInteger initTotalFrames;
    NSUInteger initSlowFrames;
    NSUInteger initFrozenFrames;
    NSArray<NSString *> *viewNames;
#endif // SENTRY_HAS_UIKIT
}

- (instancetype)initWithTransactionContext:(SENTRY_SWIFT_MIGRATION_ID(
                                               SentryTransactionContext))transactionContext
                                       hub:(nullable SentryHubInternal *)hub
{
    return [self initWithTransactionContext:transactionContext
                                        hub:hub
                              configuration:SentryTracerConfiguration.defaultConfiguration];
}

- (instancetype)initWithTransactionContext:(SENTRY_SWIFT_MIGRATION_ID(
                                               SentryTransactionContext))transactionContext
                                       hub:(nullable SentryHubInternal *)hub
                             configuration:(SentryTracerConfiguration *)configuration;
{
    SentryTransactionContext *context = transactionContext;
    if (!(self = [super initWithContext:context
#if SENTRY_HAS_UIKIT
                          framesTracker:SentryDependencyContainer.sharedInstance.framesTracker
#endif // SENTRY_HAS_UIKIT
    ])) {
        return nil;
    }

    _startSystemTime = SentryDependencyContainer.sharedInstance.dateProvider.systemTime;
    _configuration = configuration;
    _dispatchQueue = SentryDependencyContainer.sharedInstance.dispatchQueueWrapper;
    _debugImageProvider = SentryDependencyContainer.sharedInstance.debugImageProvider;

    self.transactionContext = context;
    _children = [[NSMutableArray alloc] init];
    self.hub = hub;
    self.wasFinishCalled = NO;
    _measurements = [[NSMutableDictionary alloc] init];
    self.finishStatus = kSentrySpanStatusUndefined;

#if SENTRY_HAS_UIKIT
    [hub configureScope:^(SENTRY_SWIFT_MIGRATION_ID(SentryScope) scopeObject) {
        SentryScope *scope = scopeObject;
        if (scope.currentScreen != nil) {
            self->viewNames = @[ SENTRY_UNWRAP_NULLABLE(NSString, scope.currentScreen) ];
        }
    }];

    if (viewNames == nil) {
        viewNames =
            [SentryDependencyContainer.sharedInstance.application relevantViewControllersNames];
    }

#endif // SENTRY_HAS_UIKIT

    _dispatchTimeoutLock = [[NSObject alloc] init];
    if ([self hasIdleTimeout]) {
        [self startIdleTimeout];
    }

    if ([self isAutoGeneratedTransaction]) {
        [self startDeadlineTimeout];
    }

#if SENTRY_HAS_UIKIT
    // Store current amount of frames at the beginning to be able to calculate the amount of
    // frames at the end of the transaction.
    SentryFramesTracker *framesTracker = SentryDependencyContainer.sharedInstance.framesTracker;
    if (framesTracker.isRunning) {
        SentryScreenFrames *currentFrames = framesTracker.currentFrames;
        initTotalFrames = currentFrames.total;
        initSlowFrames = currentFrames.slow;
        initFrozenFrames = currentFrames.frozen;
    }
#endif // SENTRY_HAS_UIKIT

#if SENTRY_TARGET_PROFILING_SUPPORTED
    SentryProfilingTraceDecision profilingDecision
        = sentry_profilerTraceDecision(configuration, hub, context);
    if (profilingDecision != SentryProfilingTraceDecisionNone) {
        _profilerReferenceID = sentry_startProfilerForTrace(
            profilingDecision, sentry_profilingIdFromSentryId(context.traceId));
    }
    _isProfiling = _profilerReferenceID != nil;
#endif // SENTRY_TARGET_PROFILING_SUPPORTED

    if (context.parentSpanId == nil) {
        SENTRY_LOG_DEBUG(
            @"Started root span tracer with id: %@; profilerReferenceId: %@; span id: %@",
            context.traceId.sentryIdString, _profilerReferenceID.stringValue,
            self.spanId.sentrySpanIdString);
    } else {
        SENTRY_LOG_DEBUG(@"Started child span tracer with id: %@; profilerReferenceId: %@; span "
                         @"id: %@; parent span id: %@",
            context.traceId.sentryIdString, _profilerReferenceID.stringValue,
            self.spanId.sentrySpanIdString, context.parentSpanId.sentrySpanIdString);
    }

    return self;
}

- (void)dealloc
{
#if SENTRY_TARGET_PROFILING_SUPPORTED
    if (self.isProfiling) {
        sentry_discardProfilerCorrelatedToTrace(_profilerReferenceID);
    }
#endif // SENTRY_TARGET_PROFILING_SUPPORTED
    [self cancelDeadlineTimeout];
}

- (nullable SentryTracer *)tracer
{
    return self;
}

#pragma mark - Timeouts

- (BOOL)hasIdleTimeout
{
    return _configuration.idleTimeout > 0;
}

- (nullable dispatch_block_t)dispatchBlockCreate:(void (^)(void))block
{
    if ([_dispatchQueue shouldCreateDispatchBlock]) {
        return dispatch_block_create(0, block);
    }
    return NULL;
}

- (void)dispatchCancel:(dispatch_block_t)block
{
    if ([_dispatchQueue shouldDispatchCancel]) {
        dispatch_cancel(block);
    }
}

- (void)startIdleTimeout
{
    __weak SentryTracer *weakSelf = self;
    dispatch_block_t newBlock = [self dispatchBlockCreate:^{
        if (weakSelf == nil) {
            SENTRY_LOG_DEBUG(@"WeakSelf is nil. Not doing anything.");
            return;
        }
        [weakSelf finishInternal];
    }];

    @synchronized(_dispatchTimeoutLock) {
        [self dispatchTimeout:_idleTimeoutBlock
                     newBlock:newBlock
                     interval:_configuration.idleTimeout];
        _idleTimeoutBlock = newBlock;
    }
}

- (void)cancelIdleTimeout
{
    @synchronized(_dispatchTimeoutLock) {
        if ([self hasIdleTimeout]) {
            [self dispatchCancel:_idleTimeoutBlock];
        }
    }
}

- (void)startDeadlineTimeout
{
    __weak SentryTracer *weakSelf = self;
    dispatch_block_t newBlock = [self dispatchBlockCreate:^{
        if (weakSelf == nil) {
            SENTRY_LOG_DEBUG(@"WeakSelf is nil. Not doing anything.");
            return;
        }
        [weakSelf deadlineTimeoutExceeded];
    }];

    @synchronized(_dispatchTimeoutLock) {
        [self dispatchTimeout:_deadlineTimeoutBlock
                     newBlock:newBlock
                     interval:SENTRY_AUTO_TRANSACTION_DEADLINE];
        _deadlineTimeoutBlock = newBlock;
    }
}

- (void)deadlineTimeoutExceeded
{
    SENTRY_LOG_DEBUG(@"Sentry tracer deadline exceeded");
    @synchronized(self) {
        // This try to minimize a race condition with a proper call to `finishInternal`.
        if (self.isFinished) {
            return;
        }
    }

    @synchronized(_children) {
        for (id<SentrySpan> span in _children) {
            if (![span isFinished])
                [span finishWithStatus:kSentrySpanStatusDeadlineExceeded];
        }
    }

    _finishStatus = kSentrySpanStatusDeadlineExceeded;
    [self finishInternal];
}

- (void)cancelDeadlineTimeout
{
    @synchronized(_dispatchTimeoutLock) {
        if (_deadlineTimeoutBlock != NULL) {
            [self dispatchCancel:_deadlineTimeoutBlock];
            _deadlineTimeoutBlock = NULL;
        }
    }
}

- (void)dispatchTimeout:(dispatch_block_t)currentBlock
               newBlock:(dispatch_block_t)newBlock
               interval:(NSTimeInterval)timeInterval
{
    if (currentBlock != NULL) {
        [self dispatchCancel:currentBlock];
    }

    if (newBlock == NULL) {
        SENTRY_LOG_WARN(@"Couldn't create dispatch after block. Finishing transaction.");
        // If the transaction has no children, the SDK will discard it.
        [self finishInternal];
    } else {
        [_dispatchQueue dispatchAfter:timeInterval block:newBlock];
    }
}

#pragma mark - Tracer

- (BOOL)isAutoGeneratedTransaction
{
    return _configuration.waitForChildren || [self hasIdleTimeout];
}

- (id<SentrySpan>)getActiveSpan
{
    id<SentrySpan> span;

    if (self.delegate) {
        @synchronized(_children) {
            span = (id<SentrySpan>)[self.delegate getActiveSpan];
            // The root is never in _children. Avoid scanning the growing array for every
            // sibling span when the delegate keeps the root active.
            if (span == nil || span == self || ![_children containsObject:span]) {
                span = self;
            }
        }
    } else {
        span = self;
    }

    return span;
}

- (id<SentrySpan>)startChildWithOperation:(NSString *)operation
{
    id<SentrySpan> activeSpan = [self getActiveSpan];
    if (activeSpan == self) {
        return [self startChildWithParentId:self.spanId operation:operation description:nil];
    }
    return [activeSpan startChildWithOperation:operation];
}

- (id<SentrySpan>)startChildWithOperation:(NSString *)operation
                              description:(nullable NSString *)description
{
    id<SentrySpan> activeSpan = [self getActiveSpan];
    if (activeSpan == self) {
        return [self startChildWithParentId:self.spanId
                                  operation:operation
                                description:description];
    }
    return [activeSpan startChildWithOperation:operation description:description];
}

- (SENTRY_SWIFT_MIGRATION_ID(SentrySpan))startChildWithParentId:(SentrySpanId *)parentId
                                                      operation:(NSString *)operation
                                                    description:(nullable NSString *)description
{
    [self cancelIdleTimeout];

    if (self.isFinished) {
        SENTRY_LOG_WARN(@"Starting a child with operation %@ and description %@ on a finished span "
                        @"is not supported; it won't be sent to Sentry.",
            operation, description);
        return [SentryNoOpSpan shared];
    }

    SentrySpanContext *context =
        [[SentrySpanContext alloc] initWithTraceId:self.traceId
                                            spanId:[[SentrySpanId alloc] init]
                                          parentId:parentId
                                         operation:operation
                                   spanDescription:description
                                           sampled:self.sampled];

    SentrySpanInternal *child = [[SentrySpanInternal alloc]
        initWithTracer:self
               context:context
#if SENTRY_HAS_UIKIT
         framesTracker:SentryDependencyContainer.sharedInstance.framesTracker
#endif // SENTRY_HAS_UIKIT
    ];
    child.startTimestamp = [SentryDependencyContainer.sharedInstance.dateProvider date];
    SENTRY_LOG_DEBUG(@"Started child span %@ under %@", child.spanId.sentrySpanIdString,
        parentId.sentrySpanIdString);
    @synchronized(_children) {
        [_children addObject:child];
    }

    return child;
}

- (void)spanFinished:(SENTRY_SWIFT_MIGRATION_ID(SentrySpan))finishedSpan
{
    id<SentrySpan> span = finishedSpan;
    SENTRY_LOG_DEBUG(@"Finished span %@", span.spanId.sentrySpanIdString);
    // Calling canBeFinished on self would end up in an endless loop because canBeFinished
    // calls finish again.
    if (span == self) {
        SENTRY_LOG_DEBUG(@"Cannot call finish on span with id %@", span.spanId.sentrySpanIdString);
        return;
    }

    SENTRY_LOG_DEBUG(@"Checking if tracer %@ (profileReferenceId %@) can be finished",
        self.traceId.sentryIdString, _profilerReferenceID.stringValue);
    [self canBeFinished];
}

- (nullable SentryTraceContext *)traceContext
{
    if (_traceContext == nil) {
        @synchronized(self) {
            if (_traceContext == nil) {
                _traceContext = [[SentryTraceContext alloc] initWithTracer:self
                                                                     scope:_hub.scope
                                                                   options:_hub.client.options
                        ?: SentrySDKInternal.options]; // We should remove static classes and
                                                       // always inject dependencies.
            }
        }
    }
    return _traceContext;
}

- (NSArray<SentrySpanInternal *> *)children
{
    @synchronized(_children) {
        return (NSArray<SentrySpanInternal *> *)[_children copy];
    }
}

- (void)setMeasurement:(NSString *)name value:(NSNumber *)value
{
    SentryMeasurementValue *measurement = [[SentryMeasurementValue alloc] initWithValue:value];

    [self setMeasurement:name measurement:measurement];
}

- (void)setMeasurement:(NSString *)name value:(NSNumber *)value unit:(SentryMeasurementUnit *)unit
{

    SentryMeasurementValue *measurement = [[SentryMeasurementValue alloc] initWithValue:value
                                                                                   unit:unit];
    [self setMeasurement:name measurement:measurement];
}

- (void)setMeasurement:(NSString *)name measurement:(SentryMeasurementValue *)measurement
{
    // Although name is nonnull we saw edge cases where it was nil and then leading to crashes. If
    // the name is nil we can discard the measurement
    if (name == nil) {
        SENTRY_LOG_ERROR(@"The name of the measurement is nil. Discarding the measurement.");
        return;
    }

    @synchronized(_measurements) {
        _measurements[name] = measurement;
    }
}

- (NSDictionary<NSString *, SentryMeasurementValue *> *)measurements
{
    @synchronized(_measurements) {
        return _measurements.copy;
    }
}

- (void)finish
{
    [self finishWithStatus:kSentrySpanStatusOk];
}

- (void)finishWithStatus:(SentrySpanStatus)status
{
    SENTRY_LOG_DEBUG(@"Finished trace with tracer profilerReferenceId: %@ and status: %@",
        self.profilerReferenceID.stringValue, sentry_spanStatusName(status));
    @synchronized(self) {
        self.wasFinishCalled = YES;
    }
    _finishStatus = status;
    [self canBeFinished];
}

- (void)finishForCrash
{
    self.wasFinishCalled = YES;
    _finishStatus = kSentrySpanStatusInternalError;

    // We don't need to clean up during finish cause we're crashing, and the cleanup can execute
    // code that leads to the app hanging and not terminating.
    BOOL discardTransaction = [self finishTracer:kSentrySpanStatusInternalError shouldCleanUp:NO];
    if (discardTransaction) {
        return;
    }

    SentryTransaction *transaction = [self toTransaction];

    [_hub saveCrashTransaction:transaction];
}

- (void)canBeFinished
{
    // Transaction already finished and captured.
    // Sending another transaction and spans with
    // the same SentryId would be an error.
    if (self.isFinished) {
        SENTRY_LOG_DEBUG(@"Span with id %@ is already finished", self.spanId.sentrySpanIdString);
        return;
    }

    BOOL hasUnfinishedChildSpansToWaitFor = [self hasUnfinishedChildSpansToWaitFor];

    @synchronized(self) {
        if (!self.wasFinishCalled && !hasUnfinishedChildSpansToWaitFor && [self hasIdleTimeout]) {
            SENTRY_LOG_DEBUG(
                @"Span with id %@ isn't waiting on children and needs idle timeout dispatched.",
                self.spanId.sentrySpanIdString);
            [self startIdleTimeout];
            return;
        }

        if (!self.wasFinishCalled || hasUnfinishedChildSpansToWaitFor) {
            SENTRY_LOG_DEBUG(
                @"Span with id %@ has children but hasn't finished yet so isn't waiting "
                @"for them right now.",
                self.spanId.sentrySpanIdString);
            return;
        }
    }

    SENTRY_LOG_DEBUG(@"Can finish tracer %@ (profileReferenceId %@)", self.traceId.sentryIdString,
        _profilerReferenceID.stringValue);

    [self finishInternal];
}

- (BOOL)hasUnfinishedChildSpansToWaitFor
{
    if (!self.configuration.waitForChildren) {
        return NO;
    }

    @synchronized(_children) {
        for (id<SentrySpan> span in _children) {
            if (self.shouldIgnoreWaitForChildrenCallback != nil
                && self.shouldIgnoreWaitForChildrenCallback(span)) {
                continue;
            }
            if (![span isFinished])
                return YES;
        }
        return NO;
    }
}

- (void)finishInternal
{
    BOOL discardTransaction = [self finishTracer:kSentrySpanStatusDeadlineExceeded
                                   shouldCleanUp:YES];
    if (discardTransaction) {
        SENTRY_LOG_DEBUG(@"Discarding transaction for trace %@ (profileReferenceId %@)",
            self.traceId.sentryIdString, _profilerReferenceID.stringValue);
        return;
    }

    SentryTransaction *transaction = [self toTransaction];

#if SENTRY_TARGET_PROFILING_SUPPORTED
    SentryDispatchQueueWrapper *dispatchQueue = _dispatchQueue;
    SentryProfilingDispatch dispatchAsync
        = ^(dispatch_block_t block) { [dispatchQueue dispatchAsyncWithBlock:block]; };
    BOOL isLaunchTrace = self == (SentryTracer *)SentryLaunchProfiling.launchTracer;
    BOOL continuousTraceProfiling
        = _isProfiling && sentry_profilerUsesTraceLifecycle([_hub getClient]);
    sentry_finishProfiledTransaction(_hub, dispatchAsync, transaction, _isProfiling, isLaunchTrace,
        continuousTraceProfiling, self.startTimestamp, _startSystemTime
#    if SENTRY_HAS_UIKIT
        ,
        appStartMeasurement
#    endif // SENTRY_HAS_UIKIT
    );
    _isProfiling = NO;
#else
    [_hub captureTransaction:transaction withScope:_hub.scope];
#endif // SENTRY_TARGET_PROFILING_SUPPORTED
}

- (BOOL)finishTracer:(SentrySpanStatus)unfinishedSpansFinishStatus shouldCleanUp:(BOOL)shouldCleanUp
{
    if (shouldCleanUp) {
        [self cancelDeadlineTimeout];
    }

    if (self.isFinished) {
        SENTRY_LOG_DEBUG(@"Tracer %@ was already finished.", _traceContext.traceId.sentryIdString);
        return YES;
    }
    @synchronized(self) {
        if (self.isFinished) {
            SENTRY_LOG_DEBUG(@"Tracer %@ was already finished after synchronizing.",
                _traceContext.traceId.sentryIdString);
            return YES;
        }
        // Keep existing status of auto generated transactions if set by the user.

        if ([self isAutoGeneratedTransaction] && !self.wasFinishCalled
            && self.status != kSentrySpanStatusUndefined) {
            _finishStatus = self.status;
        }
        [super finishWithStatus:_finishStatus];
    }
#if SENTRY_HAS_UIKIT
    // Standalone app start transactions carry their measurement directly in the configuration,
    // bypassing the global static in SentryAppStartMeasurementProvider. The main advantage is
    // avoiding a race condition between the app start tracker producing the measurement and
    // the first UIViewController transaction consuming it. We don't change the existing
    // UIViewController/AppStart path below because it's bulletproof and we'll likely remove
    // it once standalone app start tracing is stable.
    if ([self isStandaloneAppStartTransaction] && _configuration.appStartMeasurement != nil) {
        appStartMeasurement = _configuration.appStartMeasurement;
    } else {
        appStartMeasurement =
            [SentryAppStartMeasurementProvider appStartMeasurementForOperation:self.operation
                                                                startTimestamp:self.startTimestamp];
    }

    if (appStartMeasurement != nil) {
        [self updateStartTime:appStartMeasurement.appStartTimestamp];
    }
#endif // SENTRY_HAS_UIKIT

    if (shouldCleanUp) {
        [self.delegate tracerDidFinish:self];

        if (self.finishCallback) {
            self.finishCallback(self);

            // The callback will only be executed once. No need to keep the reference and we avoid
            // potential retain cycles.
            self.finishCallback = nil;
        }
    }

    // Prewarming can execute code up to viewDidLoad of a UIViewController, and keep the app in the
    // background. This can lead to auto-generated transactions lasting for minutes or even hours.
    // Therefore, we drop transactions lasting longer than SENTRY_AUTO_TRANSACTION_MAX_DURATION.
    NSTimeInterval transactionDuration =
        [self.timestamp timeIntervalSinceDate:SENTRY_UNWRAP_NULLABLE(NSDate, self.startTimestamp)];
    if ([self isAutoGeneratedTransaction]
        && transactionDuration >= SENTRY_AUTO_TRANSACTION_MAX_DURATION) {
        SENTRY_LOG_INFO(@"Auto generated transaction exceeded the max duration of %f seconds. Not "
                        @"capturing transaction.",
            SENTRY_AUTO_TRANSACTION_MAX_DURATION);
        return YES;
    }

    if (_hub == nil) {
        SENTRY_LOG_DEBUG(
            @"Hub was nil for tracer %@, nothing to do.", _traceContext.traceId.sentryIdString);
        return YES;
    }

    if (shouldCleanUp) {
        id<SentrySpan> _Nullable currentSpan = [_hub.scope span];
        if (currentSpan == self) {
            [_hub.scope setSpan:nil];
        }
    }

    if (self.configuration.finishMustBeCalled && !self.wasFinishCalled) {
        SENTRY_LOG_DEBUG(
            @"Not capturing transaction because finish was not called before timing out.");
        return YES;
    }

    @synchronized(_children) {
        if (_configuration.idleTimeout > 0.0 && _children.count == 0) {
            SENTRY_LOG_DEBUG(@"Was waiting for timeout for UI event trace but it had no children, "
                             @"will not keep transaction.");
            return YES;
        }

        for (id<SentrySpan> span in _children) {
            // Crash snapshots still finalize children. For normal captures, Relay fills in
            // missing end timestamps without the SDK changing unfinished spans.
            if (!span.isFinished && !shouldCleanUp) {
                [span finishWithStatus:unfinishedSpansFinishStatus];

                // Unfinished children should have the same
                // end timestamp as their parent transaction
                span.timestamp = self.timestamp;
            }
        }

        if ([self isAutoGeneratedTransaction]) {
            [self trimEndTimestamp];
        }
    }

    return NO;
}

- (void)trimEndTimestamp
{
    NSDate *oldest = self.startTimestamp;

    @synchronized(_children) {
        for (id<SentrySpan> childSpan in _children) {
            // Relay uses the transaction's end timestamp for unfinished children.
            if (!childSpan.isFinished) {
                return;
            }
            if (childSpan.timestamp &&
                [oldest compare:SENTRY_UNWRAP_NULLABLE(NSDate, childSpan.timestamp)]
                    == NSOrderedAscending) {
                oldest = childSpan.timestamp;
            }
        }
    }

    if (oldest) {
        self.timestamp = oldest;
    }
}

- (void)updateStartTime:(NSDate *)startTime
{
    super.startTimestamp = startTime;
    _startTimeChanged = YES;
}

- (SentryTransaction *)toTransaction
{

    NSUInteger capacity;
#if SENTRY_HAS_UIKIT
    [self addFrameStatistics];

    NSArray<id<SentrySpan>> *appStartSpans = [self isStandaloneAppStartTransaction]
        ? [SentryBuildAppStartSpans buildStandaloneAppStartSpansForTracer:self
                                                      appStartMeasurement:appStartMeasurement]
        : [SentryBuildAppStartSpans buildAppStartSpansForTracer:self
                                            appStartMeasurement:appStartMeasurement];
    capacity = _children.count + appStartSpans.count;
#else
    capacity = _children.count;
#endif // SENTRY_HAS_UIKIT

    NSMutableArray<id<SentrySpan>> *spans = [[NSMutableArray alloc] initWithCapacity:capacity];

    @synchronized(_children) {
        [spans addObjectsFromArray:_children];
    }

#if SENTRY_HAS_UIKIT
    [spans addObjectsFromArray:appStartSpans];
#endif // SENTRY_HAS_UIKIT

    SentryTransaction *transaction = [[SentryTransaction alloc] initWithTrace:self children:spans];
    SentryTransactionContext *transactionContext = self.transactionContext;
    transaction.transaction = transactionContext.name;

    NSMutableArray *framesOfAllSpans = [NSMutableArray array];
    if ([(SentrySpanInternal *)self frames]) {
        [framesOfAllSpans addObjectsFromArray:SENTRY_UNWRAP_NULLABLE(NSArray<SentryFrame *>,
                                                  [(SentrySpanInternal *)self frames])];
    }

    for (SentrySpanInternal *span in spans) {
        if (span.frames) {
            [framesOfAllSpans
                addObjectsFromArray:SENTRY_UNWRAP_NULLABLE(NSArray<SentryFrame *>, span.frames)];
        }
    }

    if (framesOfAllSpans.count > 0) {
        SentryDebugImageProvider *debugImageProvider
            = SentryDependencyContainer.sharedInstance.debugImageProvider;
        transaction.debugMeta =
            [debugImageProvider getDebugImagesFromCacheForFrames:framesOfAllSpans];
    }

#if SENTRY_HAS_UIKIT
    [self addAppStartMeasurements:transaction];

    if ([viewNames count] > 0) {
        transaction.viewNames = viewNames;
    }
#endif // SENTRY_HAS_UIKIT

    return transaction;
}

#if SENTRY_HAS_UIKIT

- (BOOL)isStandaloneAppStartTransaction
{
    return [StandaloneAppStartTransactionHelper
        isStandaloneAppStartTransactionWithOperation:self.operation
                                              origin:self.origin];
}

- (void)addAppStartMeasurements:(SentryTransaction *)transaction
{
    if (appStartMeasurement != nil && appStartMeasurement.type != SentryAppStartTypeUnknown) {
        NSString *legacyType = nil;
        NSString *vitalsType = nil;
        NSString *appContextType = nil;
        if (appStartMeasurement.type == SentryAppStartTypeCold) {
            legacyType = @"app_start_cold";
            vitalsType = SentrySpanDataKeyAppVitalsStartColdValue;
            appContextType = @"cold";
        } else if (appStartMeasurement.type == SentryAppStartTypeWarm) {
            legacyType = @"app_start_warm";
            vitalsType = SentrySpanDataKeyAppVitalsStartWarmValue;
            appContextType = @"warm";
        }

        if (vitalsType != nil && appContextType != nil) {
            BOOL isStandalone = [self isStandaloneAppStartTransaction];
            NSTimeInterval duration = isStandalone ? appStartMeasurement.effectiveDuration
                                                   : appStartMeasurement.duration;
            NSNumber *durationMs = @(duration * 1000);

            NSString *appStartType = (!isStandalone && appStartMeasurement.isPreWarmed)
                ? [NSString stringWithFormat:@"%@.prewarmed", appContextType]
                : appContextType;
            if (isStandalone) {
                NSString *screen = [SentryAppStartMeasurementProvider consumeAppStartScreen];
                [self setDataValue:durationMs forKey:vitalsType];
                [self setDataValue:durationMs forKey:SentrySpanDataKeyAppVitalsStartValue];
                [self setDataValue:appStartType forKey:SentrySpanDataKeyAppVitalsStartType];
                [self setDataValue:@(appStartMeasurement.isPreWarmed)
                            forKey:SentrySpanDataKeyAppVitalsStartPrewarmed];
                if (screen != nil) {
                    [self setDataValue:screen forKey:SentrySpanDataKeyAppVitalsStartScreen];
                }
                [self setDataValue:@"launch" forKey:SentrySpanDataKeyAppVitalsStartReason];

                for (id<SentrySpan> span in transaction.spans) {
                    [span setDataValue:appStartType forKey:SentrySpanDataKeyAppVitalsStartType];
                    if (screen != nil) {
                        [span setDataValue:screen forKey:SentrySpanDataKeyAppVitalsStartScreen];
                    }
                }
            } else {
                [self setMeasurement:legacyType value:durationMs];
            }
            NSMutableDictionary *context =
                [[NSMutableDictionary alloc] initWithDictionary:[transaction context] ?: @{ }];
            NSDictionary *appContext = @{ @"app" : @ { @"start_type" : appStartType } };
            [SentryDictionary mergeEntriesFromDictionary:appContext intoDictionary:context];
            [transaction setContext:context];

            // The backend calculates statistics on the number and size of debug images for app
            // start transactions. Therefore, we add all debug images here.
            transaction.debugMeta = [self.debugImageProvider getDebugImagesFromCache];
        }
    }
}

- (void)addFrameStatistics
{
    SentryFramesTracker *framesTracker = SentryDependencyContainer.sharedInstance.framesTracker;
    if (framesTracker.isRunning) {
        CFTimeInterval framesDelay = [framesTracker
             getFramesDelaySPI:self.startSystemTime
            endSystemTimestamp:SentryDependencyContainer.sharedInstance.dateProvider.systemTime]
                                         .delayDuration;

        if (framesDelay >= 0) {
            [self setDataValue:@(framesDelay) forKey:@"frames.delay"];
            SENTRY_LOG_DEBUG(@"Frames Delay:%f ms", framesDelay * 1000);
        }

        if (!_startTimeChanged) {
            SentryScreenFrames *currentFrames = framesTracker.currentFrames;
            NSInteger totalFrames = currentFrames.total - initTotalFrames;
            NSInteger slowFrames = currentFrames.slow - initSlowFrames;
            NSInteger frozenFrames = currentFrames.frozen - initFrozenFrames;

            if ([SentryFramesTracker shouldAddSlowFrozenFramesDataWithTotalFrames:totalFrames
                                                                       slowFrames:slowFrames
                                                                     frozenFrames:frozenFrames]) {
                [self setMeasurement:@"frames_total" value:@(totalFrames)];
                [self setMeasurement:@"frames_slow" value:@(slowFrames)];
                [self setMeasurement:@"frames_frozen" value:@(frozenFrames)];

                SENTRY_LOG_DEBUG(@"Frames for transaction \"%@\" Total:%ld Slow:%ld "
                                 @"Frozen:%ld",
                    self.operation, (long)totalFrames, (long)slowFrames, (long)frozenFrames);
            }
        }
    }
}

#endif // SENTRY_HAS_UIKIT

+ (nullable SentryTracer *)getTracer:(SENTRY_SWIFT_MIGRATION_ID(SentrySpan)_Nullable)span
{
    if (span == nil) {
        return nil;
    }

    if ([span isKindOfClass:[SentryTracer class]]) {
        return (SentryTracer *)span;
    } else if ([span isKindOfClass:[SentrySpanInternal class]]) {
        return [(SentrySpanInternal *)span tracer];
    }
    return nil;
}

@end

#if !SDK_V10
// Swift cannot declare this conformance: SentrySerializable's NSObject initializer requirement
// would make TraceContext.init() required and break external subclasses.
@interface SentryTraceContext (SentrySerializableConformance) <SentrySerializable>
@end

@implementation SentryTraceContext (SentrySerializableConformance)
@end
#endif // !SDK_V10

NS_ASSUME_NONNULL_END
