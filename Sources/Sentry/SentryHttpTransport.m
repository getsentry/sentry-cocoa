#import "SentryHttpTransport.h"
#import "SentryEnvelopeRateLimit.h"
#import "SentryEvent.h"
#import "SentryInternalDefines.h"
#import "SentryLogC.h"
#import "SentrySerialization.h"
#import "SentrySwift.h"

@interface SentryHttpTransport () <SentryReachabilityObserver>

@property (nonatomic, readonly) NSTimeInterval cachedEnvelopeSendDelay;
@property (nonatomic, strong) SentryFileManager *fileManager;
@property (nonatomic, strong) id<SentryRequestManager> requestManager;
@property (nonatomic, strong) SentryNSURLRequestBuilder *requestBuilder;
@property (nonatomic, strong) SentryDsn *dsn;
@property (nonatomic) BOOL sendClientReports;
@property (nonatomic, strong) id<SentryRateLimits> rateLimits;
@property (nonatomic, strong) SentryEnvelopeRateLimit *envelopeRateLimit;
@property (nonatomic, strong) SentryDispatchQueueWrapper *dispatchQueue;
/**
 * The group of the flush in progress, or @c nil when no flush is in progress.
 */
@property (nullable, nonatomic, strong) dispatch_group_t flushGroup;

/**
 * Whether the block the flush in progress dispatched has started running. Until then,
 * @c finishedSending doesn't end the flush, because a drain queued ahead of that block can finish
 * before the envelopes captured before the flush are stored.
 */
@property (nonatomic) BOOL hasFlushDrainStarted;

/**
 * Whether the flush in progress only waits for high-priority envelopes instead of draining the
 * whole cache. Guarded by synchronizing on @c self.
 */
@property (nonatomic) BOOL isFlushingHighPriorityOnly;

/**
 * Whether the request currently in flight is an envelope popped from @c notStoredEnvelopes.
 * Guarded by synchronizing on @c self.
 */
@property (nonatomic) BOOL isSendingNotStoredEnvelope;

@property (nonatomic, strong) id<SentryCurrentDateProvider> dateProvider;
@property (nonatomic, strong) SentryReachability *reachability;

#if defined(DEBUG) // Test support.
@property (nullable, nonatomic, strong) void (^startFlushCallback)(void);
@property (nullable, nonatomic, copy) void (^flushWaitFinishedCallback)(void);
#endif // defined(DEBUG)

/**
 * Relay expects the discarded events split by data category and reason; see
 * https://develop.sentry.dev/sdk/client-reports/#envelope-item-payload.
 * We could use nested dictionaries, but instead, we use a dictionary with key
 * @c data-category:reason and value @c SentryDiscardedEvent because it's easier to read and type.
 */
@property (nonatomic, strong)
    NSMutableDictionary<NSString *, SentryDiscardedEvent *> *discardedEvents;

@property (nonatomic, strong) NSMutableArray<SentryEnvelope *> *notStoredEnvelopes;

/**
 * Paths of stored high-priority envelopes (for example, fatal events from a previous run) that are
 * sent before the oldest cached envelope. Fatal events are created on the launch after the exit, so
 * they are always the newest envelopes and would otherwise be sent last. This is only kept in
 * memory and doesn't change the eviction order. If the app terminates before sending them, the next
 * launch sends them in the regular oldest-first order.
 */
@property (nonatomic, strong) NSMutableArray<NSString *> *highPriorityEnvelopePaths;

/**
 * Synching with a dispatch queue to have concurrent reads and writes as barrier blocks is roughly
 * 30% slower than using atomic here.
 */
@property (atomic) BOOL isSending;

@end

@implementation SentryHttpTransport

- (id)initWithDsn:(SentryDsn *)dsn
          sendClientReports:(BOOL)sendClientReports
    cachedEnvelopeSendDelay:(NSTimeInterval)cachedEnvelopeSendDelay
               dateProvider:(id<SentryCurrentDateProvider>)dateProvider
                fileManager:(SentryFileManager *)fileManager
             requestManager:(id<SentryRequestManager>)requestManager
             requestBuilder:(SentryNSURLRequestBuilder *)requestBuilder
                 rateLimits:(id<SentryRateLimits>)rateLimits
          envelopeRateLimit:(SentryEnvelopeRateLimit *)envelopeRateLimit
       dispatchQueueWrapper:(SentryDispatchQueueWrapper *)dispatchQueueWrapper
               reachability:(SentryReachability *)reachability
{
    if (self = [super init]) {
        self.dsn = dsn;
        self.sendClientReports = sendClientReports;
        _cachedEnvelopeSendDelay = cachedEnvelopeSendDelay;
        self.requestManager = requestManager;
        self.requestBuilder = requestBuilder;
        self.fileManager = fileManager;
        self.rateLimits = rateLimits;
        self.envelopeRateLimit = envelopeRateLimit;
        self.dispatchQueue = dispatchQueueWrapper;
        self.dateProvider = dateProvider;
        self.reachability = reachability;
        _isSending = NO;
        self.discardedEvents = [[NSMutableDictionary alloc] init];
        self.notStoredEnvelopes = [[NSMutableArray alloc] init];
        self.highPriorityEnvelopePaths = [[NSMutableArray alloc] init];
        [self.envelopeRateLimit setDelegate:self];
        typeof(self) __weak weakSelf = self;
        [self.fileManager
            setEnvelopeDeletedCallback:^(SentryEnvelopeItem *item, SentryDataCategory category) {
                [weakSelf envelopeItemDeleted:item withCategory:category];
            }];

        [self sendAllCachedEnvelopes];

        [self.reachability addObserver:self];
    }
    return self;
}

- (void)connectivityChanged:(BOOL)connected typeDescription:(nonnull NSString *)typeDescription
{
    if (connected) {
        SENTRY_LOG_DEBUG(@"Internet connection is back.");
        __weak SentryHttpTransport *weakSelf = self;
        [self.dispatchQueue dispatchAsyncWithBlock:^{ [weakSelf sendAllCachedEnvelopes]; }];
    } else {
        SENTRY_LOG_DEBUG(@"Lost internet connection.");
    }
}

- (void)dealloc
{
    [self.reachability removeObserver:self];
}

- (void)sendEnvelope:(SentryEnvelope *)envelope
{
    // Read this before removing rate-limited items or adding a client report, because both
    // create a new envelope.
    BOOL isHighPriority = envelope.isHighPriority;
    envelope = [self.envelopeRateLimit removeRateLimitedItems:envelope];

    if (envelope.items.count == 0) {
        SENTRY_LOG_WARN(@"RateLimit is active for all envelope items.");
        return;
    }

    SentryEnvelope *envelopeToStore = [self addClientReportTo:envelope];

    // With this we accept a tradeoff. We might lose some envelopes when a hard crash happens,
    // because this being done on a background thread, but instead we don't block the calling
    // thread, which could be the main thread.
    __weak SentryHttpTransport *weakSelf = self;
    [self.dispatchQueue dispatchAsyncWithBlock:^{
        NSString *path = [weakSelf.fileManager storeEnvelope:envelopeToStore];
        if (path == nil) {
            SENTRY_LOG_DEBUG(@"Could not store envelope. Schedule for sending.");
            @synchronized(weakSelf.notStoredEnvelopes) {
                [weakSelf.notStoredEnvelopes addObject:envelopeToStore];
            }
        } else if (isHighPriority) {
            SENTRY_LOG_DEBUG(@"Stored high-priority envelope. Schedule for sending first.");
            @synchronized(weakSelf.highPriorityEnvelopePaths) {
                [weakSelf.highPriorityEnvelopePaths
                    addObject:SENTRY_UNWRAP_NULLABLE(NSString, path)];
            }
        }
        [weakSelf sendAllCachedEnvelopes];
    }];
}

- (void)storeEnvelope:(SentryEnvelope *)envelope
{
    [self.fileManager storeEnvelope:envelope];
}

- (void)recordLostEvent:(SentryDataCategory)category reason:(SentryDiscardReason)reason
{
    [self recordLostEvent:category reason:reason quantity:1];
}

- (void)recordLostEvent:(SentryDataCategory)category
                 reason:(SentryDiscardReason)reason
               quantity:(NSUInteger)quantity
{
    if (!self.sendClientReports) {
        return;
    }

    NSString *key = [NSString stringWithFormat:@"%@:%@",
        [SentryDataCategoryMapper nameFor:category], [SentryDiscardReasonMapper nameFor:reason]];

    @synchronized(self.discardedEvents) {
        SentryDiscardedEvent *event = self.discardedEvents[key];
        if (event != nil) {
            quantity = event.quantity + quantity;
        }

        event =
            [[SentryDiscardedEvent alloc] initWithReason:[SentryDiscardReasonMapper nameFor:reason]
                                                category:[SentryDataCategoryMapper nameFor:category]
                                                quantity:quantity];

        self.discardedEvents[key] = event;
    }
}

#if defined(DEBUG) // Test support.
- (void)setStartFlushCallback:(void (^)(void))callback
{
    _startFlushCallback = callback;
}

- (void)setFlushWaitFinishedCallback:(nullable void (^)(void))callback
{
    @synchronized(self) {
        _flushWaitFinishedCallback = [callback copy];
    }
}
#endif // defined(DEBUG)

- (SentryFlushResult)flush:(NSTimeInterval)timeout
{
    return [self flush:timeout highPriorityOnly:NO];
}

- (SentryFlushResult)flushHighPriorityEnvelopes:(NSTimeInterval)timeout
{
    return [self flush:timeout highPriorityOnly:YES];
}

- (SentryFlushResult)flush:(NSTimeInterval)timeout highPriorityOnly:(BOOL)highPriorityOnly
{
    // Calculate the dispatch time of the flush duration as early as possible to guarantee an exact
    // flush duration. Any code up to the dispatch_group_wait can take a couple of ms, adding up to
    // the flush duration.
    dispatch_time_t delta = (int64_t)(timeout * (NSTimeInterval)NSEC_PER_SEC);
    dispatch_time_t dispatchTimeout = dispatch_time(DISPATCH_TIME_NOW, delta);

    dispatch_group_t flushGroup;
    @synchronized(self) {
        if (self.flushGroup != nil) {
            SENTRY_LOG_DEBUG(@"Already flushing.");
            return SentryFlushResultAlreadyFlushing;
        }

        SENTRY_LOG_DEBUG(@"Start flushing.");

        flushGroup = dispatch_group_create();
        dispatch_group_enter(flushGroup);
        self.flushGroup = flushGroup;
        self.hasFlushDrainStarted = NO;
        self.isFlushingHighPriorityOnly = highPriorityOnly;
#if defined(DEBUG) // Test support.
        if (self.startFlushCallback != nil) {
            self.startFlushCallback();
        }
#endif // defined(DEBUG)
    }

    // We are waiting for the dispatch group below, which finished sending leaves once the block
    // below has started, and which we leave ourselves after waiting. As
    // sendAllCachedEnvelopes does some IO, it could block the calling thread longer than the
    // desired flush duration. Therefore, we dispatch the sendAllCachedEnvelopes async. Furthermore,
    // when calling flush directly after captureEnvelope, it could happen that SDK doesn't store the
    // envelope to disk, which happens async, before starting to flush.
    [self.dispatchQueue dispatchAsyncWithBlock:^{
        [self startFlushDrainForGroup:flushGroup];
        [self sendAllCachedEnvelopes];
    }];

    intptr_t result = dispatch_group_wait(flushGroup, dispatchTimeout);

#if defined(DEBUG) // Test support.
    void (^flushWaitFinishedCallback)(void);
    @synchronized(self) {
        flushWaitFinishedCallback = self.flushWaitFinishedCallback;
    }
    if (flushWaitFinishedCallback != nil) {
        flushWaitFinishedCallback();
    }
#endif // defined(DEBUG)

    // Every `dispatch_group_enter` must have a corresponding `dispatch_group_leave`. If no drain
    // ended this flush, leave the group here. This never ends a later flush.
    [self stopFlushingGroup:flushGroup];

    if (result == 0) {
        SENTRY_LOG_DEBUG(@"Finished flushing.");
        return SentryFlushResultSuccess;
    } else {
        SENTRY_LOG_WARN(@"Flushing timed out.");
        return SentryFlushResultTimedOut;
    }
}

- (void)startFlushDrainForGroup:(dispatch_group_t)flushGroup
{
    @synchronized(self) {
        if (self.flushGroup == flushGroup) {
            self.hasFlushDrainStarted = YES;
            [self stopHighPriorityFlushIfDoneLocked];
        }
    }
}

- (void)stopFlushingGroup:(dispatch_group_t)flushGroup
{
    @synchronized(self) {
        if (self.flushGroup == flushGroup) {
            SENTRY_LOG_DEBUG(@"Stop flushing.");
            self.flushGroup = nil;
            self.isFlushingHighPriorityOnly = NO;
            dispatch_group_leave(flushGroup);
        }
    }
}

- (BOOL)hasPendingHighPriorityEnvelopesLocked
{
    if (self.isSendingNotStoredEnvelope) {
        return YES;
    }
    @synchronized(self.highPriorityEnvelopePaths) {
        if (self.highPriorityEnvelopePaths.count > 0) {
            return YES;
        }
    }
    @synchronized(self.notStoredEnvelopes) {
        if (self.notStoredEnvelopes.count > 0) {
            return YES;
        }
    }
    return NO;
}

- (void)stopHighPriorityFlushIfDoneLocked
{
    dispatch_group_t flushGroup = self.flushGroup;
    if (flushGroup != nil && self.hasFlushDrainStarted && self.isFlushingHighPriorityOnly
        && ![self hasPendingHighPriorityEnvelopesLocked]) {
        [self stopFlushingGroup:flushGroup];
    }
}

/**
 * SentryEnvelopeRateLimitDelegate.
 */
- (void)envelopeItemDropped:(SentryEnvelopeItem *)envelopeItem
               withCategory:(SentryDataCategory)dataCategory;
{
    SENTRY_LOG_WARN(@"Envelope item dropped due to exceeding rate limit. Category: %@",
        [SentryDataCategoryMapper nameFor:dataCategory]);
    [self recordLostEnvelopeItem:envelopeItem
                        category:dataCategory
                          reason:SentryDiscardReasonRateLimitBackoff];
    [self recordLostSpans:envelopeItem reason:SentryDiscardReasonRateLimitBackoff];
    [self recordLostLogBytes:envelopeItem reason:SentryDiscardReasonRateLimitBackoff];
    [self recordLostTraceMetricBytes:envelopeItem reason:SentryDiscardReasonRateLimitBackoff];
}

- (void)envelopeItemDeleted:(SentryEnvelopeItem *)envelopeItem
               withCategory:(SentryDataCategory)dataCategory
{
    [self recordLostEnvelopeItem:envelopeItem
                        category:dataCategory
                          reason:SentryDiscardReasonCacheOverflow];
    [self recordLostSpans:envelopeItem reason:SentryDiscardReasonCacheOverflow];
    [self recordLostLogBytes:envelopeItem reason:SentryDiscardReasonCacheOverflow];
    [self recordLostTraceMetricBytes:envelopeItem reason:SentryDiscardReasonCacheOverflow];
}

#pragma mark private methods

- (SentryEnvelope *)addClientReportTo:(SentryEnvelope *)envelope
{
    if (!self.sendClientReports) {
        return envelope;
    }

    NSArray<SentryDiscardedEvent *> *events;

    @synchronized(self.discardedEvents) {
        if (self.discardedEvents.count == 0) {
            return envelope;
        }

        events = [self.discardedEvents allValues];
        [self.discardedEvents removeAllObjects];
    }

    SentryClientReport *clientReport =
        [[SentryClientReport alloc] initWithDiscardedEvents:events dateProvider:self.dateProvider];

    SentryEnvelopeItem *clientReportEnvelopeItem =
        [[SentryEnvelopeItem alloc] initWithClientReport:clientReport];

    NSMutableArray<SentryEnvelopeItem *> *currentItems =
        [[NSMutableArray alloc] initWithArray:envelope.items];
    [currentItems addObject:clientReportEnvelopeItem];

    return [[SentryEnvelope alloc] initWithHeader:envelope.header items:currentItems];
}

- (void)sendAllCachedEnvelopes
{
    SENTRY_LOG_DEBUG(@"sendAllCachedEnvelopes start.");

    @synchronized(self) {
        if (self.isSending) {
            SENTRY_LOG_DEBUG(@"Already sending.");
            return;
        }
        if (![self.requestManager isReady]) {
            SENTRY_LOG_DEBUG(@"Request manager not ready.");
            return;
        }
        self.isSending = YES;
    }

    SentryEnvelope *envelope;
    NSString *envelopeFilePath;

    @synchronized(self) {
        @synchronized(self.notStoredEnvelopes) {
            if (self.notStoredEnvelopes.count > 0) {
                envelope = self.notStoredEnvelopes[0];
                [self.notStoredEnvelopes removeObjectAtIndex:0];
                self.isSendingNotStoredEnvelope = YES;
            }
        }
    }

    if (envelope == nil) {
        SentryFileContents *envelopeFileContents = [self getNextHighPriorityEnvelope];
        if (nil == envelopeFileContents) {
            @synchronized(self) {
                [self stopHighPriorityFlushIfDoneLocked];
            }
            envelopeFileContents = [self.fileManager getOldestEnvelope];
        }
        if (nil == envelopeFileContents) {
            SENTRY_LOG_DEBUG(@"No envelopes left to send.");
            [self finishedSending];
            return;
        }

        envelopeFilePath = envelopeFileContents.path;

        envelope = [SentrySerializationSwift envelopeWithData:envelopeFileContents.contents];
        if (nil == envelope) {
            SENTRY_LOG_DEBUG(@"Envelope contained no deserializable data.");
            [self deleteEnvelopeAndSendNext:envelopeFilePath];
            return;
        }
    }

    SentryEnvelope *rateLimitedEnvelope = [self.envelopeRateLimit removeRateLimitedItems:envelope];
    if (rateLimitedEnvelope.items.count == 0) {
        SENTRY_LOG_DEBUG(@"Envelope had no rate-limited items, nothing to send.");
        [self deleteEnvelopeAndSendNext:envelopeFilePath];
        return;
    }

    // We must set sentAt as close as possible to the transmission of the envelope to Sentry.
    rateLimitedEnvelope.header.sentAt = [self.dateProvider date];

    NSError *_Nullable requestError = nil;
    NSURLRequest *request = [self.requestBuilder createEnvelopeRequest:rateLimitedEnvelope
                                                                   dsn:self.dsn
                                                                 error:&requestError];

    if (nil == request || nil != requestError) {
        if (nil != requestError) {
            SENTRY_LOG_FATAL(@"Failed to build request to send envelope: %@.", requestError);
        }
        [self recordLostEventFor:rateLimitedEnvelope.items];
        [self deleteEnvelopeAndSendNext:envelopeFilePath];
        return;
    } else {
        [self sendEnvelope:rateLimitedEnvelope envelopePath:envelopeFilePath request:request];
    }
}

/**
 * Returns the oldest stored high-priority envelope that still exists. Paths of envelopes that
 * were deleted in the meantime, for example to stay within @c maxCacheItems, are dropped.
 */
- (nullable SentryFileContents *)getNextHighPriorityEnvelope
{
    while (YES) {
        NSString *_Nullable nullablePath;
        @synchronized(self.highPriorityEnvelopePaths) {
            nullablePath = self.highPriorityEnvelopePaths.firstObject;
        }
        if (nullablePath == nil) {
            return nil;
        }
        NSString *path = SENTRY_UNWRAP_NULLABLE(NSString, nullablePath);

        NSError *_Nullable error = nil;
        NSData *_Nullable contents = [self.fileManager readDataFromPath:path error:&error];
        if (contents != nil) {
            return
                [[SentryFileContents alloc] initWithPath:path
                                                contents:SENTRY_UNWRAP_NULLABLE(NSData, contents)];
        }

        SENTRY_LOG_DEBUG(@"Could not read high-priority envelope at %@: %@", path, error);
        @synchronized(self.highPriorityEnvelopePaths) {
            [self.highPriorityEnvelopePaths removeObject:path];
        }
    }
}

- (void)deleteEnvelopeAndSendNext:(nullable NSString *)envelopePath
{
    SENTRY_LOG_DEBUG(@"Deleting envelope and sending next.");
    if (envelopePath != nil) {
        [self.fileManager removeFileAtPath:SENTRY_UNWRAP_NULLABLE(NSString, envelopePath)];
        @synchronized(self.highPriorityEnvelopePaths) {
            [self.highPriorityEnvelopePaths
                removeObject:SENTRY_UNWRAP_NULLABLE(NSString, envelopePath)];
        }
    }
    @synchronized(self) {
        self.isSending = NO;
        self.isSendingNotStoredEnvelope = NO;
        [self stopHighPriorityFlushIfDoneLocked];
    }

    __weak SentryHttpTransport *weakSelf = self;
    dispatch_block_t block = ^{
        if (weakSelf == nil) {
            return;
        }
        [weakSelf sendAllCachedEnvelopes];
    };
    [self.dispatchQueue dispatchAfter:self.cachedEnvelopeSendDelay block:block];
}

- (void)sendEnvelope:(SentryEnvelope *)envelope
        envelopePath:(NSString *_Nullable)envelopePath
             request:(NSURLRequest *)request
{
    __weak SentryHttpTransport *weakSelf = self;
    [self.requestManager
               addRequest:request
        completionHandler:^(NSHTTPURLResponse *_Nullable response, NSError *_Nullable error) {
            if (weakSelf == nil) {
                SENTRY_LOG_DEBUG(@"WeakSelf is nil. Not doing anything.");
                return;
            }

            // When the response is nil, we can't know if the envelope made it successfully to
            // Sentry. This can happen when there's no connection, or connection was lost during
            // transmission. In that case, it's OK to retry sending later. See
            // https://develop.sentry.dev/sdk/expected-features/#dealing-with-network-failures
            if (response == nil) {
                SENTRY_LOG_DEBUG(@"Response is nil. Stopping sending and not deleting envelope. "
                                 @"Will retry sending envelope later.");
                [weakSelf finishedSending];
                return;
            }

            // If we get a response with an error (e.g., a connection dropped while reading the body
            // or an SSL error after the initial handshake), we must assume the envelope reached
            // Sentry and only care about the response status codes. Therefore, we intentionally
            // ignore the error here.
            if (error != nil) {
                SENTRY_LOG_DEBUG(@"Response is not nil. We only care about the response and assume "
                                 @"the envelope arrived at Sentry. Ignoring the error: %@",
                    error);
            }

            [weakSelf.rateLimits update:SENTRY_UNWRAP_NULLABLE(NSHTTPURLResponse, response)];

            SENTRY_LOG_DEBUG(@"Received response status code: %li", (long)response.statusCode);

            // Log specific error messages for certain HTTP status codes.
            // See https://develop.sentry.dev/sdk/expected-features/#dealing-with-network-failures
            // We didn't want to inline the logic in here, so we can have more Swift code.
            [SentryHttpTransportHttpStatusCodeLogger
                logHttpResponseErrorWithStatusCode:response.statusCode
                                          envelope:envelope
                                           request:request];

            BOOL is2xx = (response.statusCode >= 200 && response.statusCode < 300);
            BOOL is4xxOr5xx = (response.statusCode >= 400 && response.statusCode < 600);

            // Relay already records a client report for a 429, so we must not record it again
            // to avoid double-counting.
            BOOL isNotRateLimitStatusCode
                = response.statusCode != SentryHttpStatusCodeTooManyRequests;

            if (is4xxOr5xx && isNotRateLimitStatusCode) {
                [weakSelf recordLostEventFor:envelope.items];
            }

            // We must delete the envelope on all 2xx, 4xx and 5xx responses.
            if (is2xx || is4xxOr5xx) {
                [weakSelf deleteEnvelopeAndSendNext:envelopePath];
            } else {
                [weakSelf finishedSending];
            }
        }];
}

- (void)finishedSending
{
    @synchronized(self) {
        self.isSending = NO;
        self.isSendingNotStoredEnvelope = NO;
        dispatch_group_t flushGroup = self.flushGroup;
        if (flushGroup != nil && self.hasFlushDrainStarted) {
            [self stopFlushingGroup:flushGroup];
        }
    }
}

- (void)recordLostEventFor:(NSArray<SentryEnvelopeItem *> *)items
{
    for (SentryEnvelopeItem *item in items) {
        NSString *itemType = item.type;
        // We don't want to record a lost event when it's a client report.
        // It's fine to drop it silently.
        if ([itemType isEqualToString:SentryEnvelopeItemTypes.clientReport]) {
            continue;
        }
        SentryDataCategory category =
            [SentryDataCategoryMapper categoryForEnvelopeItemType:itemType];
        [self recordLostEnvelopeItem:item category:category reason:SentryDiscardReasonSendError];
        [self recordLostSpans:item reason:SentryDiscardReasonSendError];
        [self recordLostLogBytes:item reason:SentryDiscardReasonSendError];
        [self recordLostTraceMetricBytes:item reason:SentryDiscardReasonSendError];
    }
}

- (void)recordLostEnvelopeItem:(SentryEnvelopeItem *)envelopeItem
                      category:(SentryDataCategory)category
                        reason:(SentryDiscardReason)reason
{
    // Logs and metrics batch multiple items into one envelope item, and the client report must
    // count every batched item instead of the envelope item. See
    // https://develop.sentry.dev/sdk/telemetry/client-reports/#quantity-of-discarded-envelopes
    NSUInteger quantity = 1;
    NSNumber *_Nullable itemCount = envelopeItem.itemCount;
    if (itemCount != nil && itemCount.unsignedIntegerValue > 0) {
        quantity = itemCount.unsignedIntegerValue;
    }
    [self recordLostEvent:category reason:reason quantity:quantity];
}

- (void)recordLostLogBytes:(SentryEnvelopeItem *)envelopeItem reason:(SentryDiscardReason)reason
{
    if ([SentryEnvelopeItemTypes.log isEqualToString:envelopeItem.type]) {
        NSUInteger byteCount = envelopeItem.data.length;
        [self recordLostEvent:SentryDataCategoryLogByte reason:reason quantity:byteCount];
    }
}

- (void)recordLostTraceMetricBytes:(SentryEnvelopeItem *)envelopeItem
                            reason:(SentryDiscardReason)reason
{
    if ([SentryEnvelopeItemTypes.traceMetric isEqualToString:envelopeItem.type]) {
        NSUInteger byteCount = envelopeItem.data.length;
        [self recordLostEvent:SentryDataCategoryTraceMetricByte reason:reason quantity:byteCount];
    }
}

- (void)recordLostSpans:(SentryEnvelopeItem *)envelopeItem reason:(SentryDiscardReason)reason
{
    if ([SentryEnvelopeItemTypes.transaction isEqualToString:envelopeItem.type]) {
        if (envelopeItem.data == nil) {
            return;
        }
        NSDictionary *_Nullable transactionJson = [SentrySerialization
            deserializeDictionaryFromJsonData:SENTRY_UNWRAP_NULLABLE(NSData, envelopeItem.data)];
        if (transactionJson == nil) {
            return;
        }
        NSArray *spans = transactionJson[@"spans"] ?: [NSArray array];
        [self recordLostEvent:SentryDataCategorySpan reason:reason quantity:spans.count + 1];
    }
}

@end
