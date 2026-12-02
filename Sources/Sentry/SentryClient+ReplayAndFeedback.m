#import "SentryClient+ReplayAndFeedback.h"
#import "SentryId+Private.h"
#import "SentryLogC.h"
#import "SentrySwift.h"
#import "SentryTraceContext.h"

NS_ASSUME_NONNULL_BEGIN

@interface SentryClientInternal ()

- (SentryCurrentScopeStorage *)currentScopeStorage;
- (SentryTransportAdapter *)transportAdapter;

- (nullable SENTRY_SWIFT_MIGRATION_ID(
    SentryEvent))prepareEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
                    withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
       alwaysAttachStacktrace:(BOOL)alwaysAttachStacktrace;

- (nullable SENTRY_SWIFT_MIGRATION_ID(
    SentryEvent))prepareEvent:(nullable SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
                    withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
       alwaysAttachStacktrace:(BOOL)alwaysAttachStacktrace
                 isFatalEvent:(BOOL)isFatalEvent
                 currentScope:(nullable SENTRY_SWIFT_MIGRATION_ID(SentryScope))currentScope;

- (nullable SentryTraceContext *)
    getTraceStateWithEvent:(SentryEvent *)event
                 withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
              currentScope:(nullable SENTRY_SWIFT_MIGRATION_ID(SentryScope))currentScope;

- (NSArray<SENTRY_SWIFT_MIGRATION_ID(SentryAttachment)> *)
    processAttachmentsForEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
                   attachments:(NSArray<SENTRY_SWIFT_MIGRATION_ID(SentryAttachment)> *)attachments;

@end

@implementation SentryClientReplayAndFeedbackLinker
@end

@implementation SentryClientInternal (ReplayAndFeedback)

- (BOOL)isValidFeedbackEvent:(SentryEvent *)event
{
    id feedbackValue = event.context[@"feedback"];
    if (![feedbackValue isKindOfClass:[NSDictionary class]]) {
        return NO;
    }
    NSDictionary *feedback = (NSDictionary *)feedbackValue;

    id messageValue = feedback[@"message"];
    if (![messageValue isKindOfClass:[NSString class]]
        || ![SentryFeedbackValidator isValidMessage:(NSString *)messageValue]) {
        return NO;
    }

    id associatedEventId = feedback[@"associated_event_id"];
    if (associatedEventId != nil
        && (![associatedEventId isKindOfClass:[NSString class]] ||
            [SentryId sentry_parseUUIDString:(NSString *)associatedEventId] == nil)) {
        return NO;
    }

    return YES;
}

- (void)captureReplayEvent:(SentryReplayEvent *)replayEvent
           replayRecording:(SentryReplayRecording *)replayRecording
                     video:(NSURL *)videoURL
                 withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
{
    replayEvent = (SentryReplayEvent *)[self prepareEvent:replayEvent
                                                withScope:scope
                                   alwaysAttachStacktrace:NO];

    if (replayEvent == nil) {
        SENTRY_LOG_DEBUG(@"The replay event was filtered out in prepare event. "
                         @"The replay was discarded.");
        return;
    }

    // Only check the type of the returned event, as the instance could be changed in the event
    // preprocessor and before-send handlers.
    if (![replayEvent isKindOfClass:SentryReplayEvent.class]) {
        SENTRY_LOG_ERROR(@"The event preprocessor didn't update the replay event in place. The "
                         @"replay was discarded.");
        return;
    }

    SentryEnvelopeItem *videoEnvelopeItem =
        [[SentryEnvelopeItem alloc] initWithReplayEvent:replayEvent
                                        replayRecording:replayRecording
                                                  video:videoURL];

    if (videoEnvelopeItem == nil) {
        SENTRY_LOG_ERROR(@"The Session Replay segment will not be sent to Sentry because an "
                         @"Envelope Item could not be created.");
        // Record a counted lost event in case preparing the event (e.g. encoding the event) failed.
        // This is used to determine if replay events are missing due to an error in the SDK.
        [self recordLostEvent:SentryDataCategoryReplay
                       reason:SentryDiscardReasonInsufficientData
                     quantity:1];
        return;
    }

    // Hybrid SDKs may override the sdk info for a replay Event,
    // the same SDK should be used for the envelope header.
    SentryEnvelopeHeader *envelopeHeader =
        [[SentryEnvelopeHeader alloc] initWithId:replayEvent.eventId sdkInfo:replayEvent.sdk];

    SentryEnvelope *envelope = [[SentryEnvelope alloc] initWithHeader:envelopeHeader
                                                                items:@[ videoEnvelopeItem ]];
    [self captureEnvelope:envelope];
}

- (void)captureSerializedFeedback:(NSDictionary *)serializedFeedback
                      withEventId:(NSString *)feedbackEventId
                      attachments:(NSArray<SENTRY_SWIFT_MIGRATION_ID(SentryAttachment)> *)
                                      feedbackAttachments
                            scope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                     currentScope:(nullable SENTRY_SWIFT_MIGRATION_ID(SentryScope))currentScope
{
    if ([self isDisabled]) {
        [self logDisabledMessage];
        return;
    }

    SentryEvent *feedbackEvent = [[SentryEvent alloc] init];
    feedbackEvent.eventId = [[SentryId alloc] initWithUUIDString:feedbackEventId];
    feedbackEvent.type = SentryEnvelopeItemTypes.feedback;

    SentryScope *typedScope = scope;
    SentryScope *typedCurrentScope = currentScope;
    NSString *replayId = serializedFeedback[@"replay_id"] ?: typedCurrentScope.replayId ?: typedScope.replayId;
    NSUInteger optionalItems = (typedScope.span == nil ? 0 : 1) + (replayId == nil ? 0 : 1);
    NSMutableDictionary *context = [NSMutableDictionary dictionaryWithCapacity:1 + optionalItems];
    NSMutableDictionary *feedbackContext = [serializedFeedback mutableCopy];
    feedbackContext[@"replay_id"] = replayId;
    context[@"feedback"] = feedbackContext;

    if (replayId != nil) {
        NSMutableDictionary *replayContext = [NSMutableDictionary dictionaryWithCapacity:1];
        replayContext[@"replay_id"] = replayId;
        context[@"replay"] = replayContext;
    }

    feedbackEvent.context = context;

    SentryEvent *preparedEvent = [self prepareEvent:feedbackEvent
                                          withScope:scope
                             alwaysAttachStacktrace:NO
                                       isFatalEvent:NO
                                       currentScope:currentScope];

    if (preparedEvent == nil) {
        return;
    }

    // Validate the final feedback payload after event processing and before transport.
    if (![self isValidFeedbackEvent:preparedEvent]) {
        SENTRY_LOG_ERROR(@"Feedback payload is invalid and will not be sent.");
        [self recordLostEvent:SentryDataCategoryFeedback
                       reason:SentryDiscardReasonInsufficientData];
        return;
    }

    SentryTraceContext *traceContext = [self getTraceStateWithEvent:preparedEvent
                                                          withScope:scope
                                                       currentScope:currentScope];

    NSMutableArray<SentryAttachment *> *allAttachments = [NSMutableArray array];
    [allAttachments addObjectsFromArray:typedScope.attachments];
    for (SentryAttachment *attachment in typedCurrentScope.attachments) {
        if ([allAttachments indexOfObjectIdenticalTo:attachment] == NSNotFound) {
            [allAttachments addObject:attachment];
        }
    }
    NSArray<SentryAttachment *> *processedAttachments
        = (NSArray<SentryAttachment *> *)[self processAttachmentsForEvent:preparedEvent
                                                              attachments:allAttachments];
    NSArray<SentryAttachment *> *attachments = [processedAttachments
        arrayByAddingObjectsFromArray:(NSArray<SentryAttachment *> *)feedbackAttachments];

    [self.transportAdapter sendEvent:preparedEvent
                        traceContext:traceContext
                         attachments:attachments
             additionalEnvelopeItems:@[]];
}

- (void)captureSerializedFeedback:(NSDictionary *)serializedFeedback
                      withEventId:(NSString *)feedbackEventId
                      attachments:(NSArray<SENTRY_SWIFT_MIGRATION_ID(SentryAttachment)> *)
                                      feedbackAttachments
                            scope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
{
    SentryScope *cs = [self.currentScopeStorage scope];
    [self captureSerializedFeedback:serializedFeedback
                        withEventId:feedbackEventId
                        attachments:feedbackAttachments
                              scope:scope
                       currentScope:cs];
}

@end

NS_ASSUME_NONNULL_END
