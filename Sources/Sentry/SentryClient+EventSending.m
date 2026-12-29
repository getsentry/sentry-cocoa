#import "SentryClient+EventSending.h"
#import "SentryInternalDefines.h"
#import "SentryLogC.h"
#import "SentrySwift.h"

NS_ASSUME_NONNULL_BEGIN

extern NSString *const DropSessionLogMessage;

@interface SentryClientInternal ()

- (SentryCurrentScopeStorage *)currentScopeStorage;
- (SentryTransportAdapter *)transportAdapter;

- (nullable SentryEvent *)prepareEvent:(nullable SentryEvent *)event
                             withScope:(SentryScope *)scope
                alwaysAttachStacktrace:(BOOL)alwaysAttachStacktrace
                          isFatalEvent:(BOOL)isFatalEvent
                                  hint:(SentryHint *)hint;

- (nullable SentryTraceContext *)getTraceStateWithEvent:(SentryEvent *)event
                                              withScope:(SentryScope *)scope
                                           currentScope:(nullable SentryScope *)currentScope;

@end

@implementation SentryClientEventSendingLinker
@end

@implementation SentryClientInternal (EventSending)

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))sendEvent:(SENTRY_SWIFT_MIGRATION_ID(
                                                     SentryEvent))untypedEvent
                                       withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                          alwaysAttachStacktrace:(BOOL)alwaysAttachStacktrace
{
    SentryEvent *event = untypedEvent;
    SentryHint *hint = [[SentryHint alloc] init];
    return [self sendEvent:event
                      withScope:scope
         alwaysAttachStacktrace:alwaysAttachStacktrace
                   isFatalEvent:NO
        additionalEnvelopeItems:@[]
                           hint:hint];
}

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))sendEvent:(SENTRY_SWIFT_MIGRATION_ID(
                                                     SentryEvent))untypedEvent
                                       withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                          alwaysAttachStacktrace:(BOOL)alwaysAttachStacktrace
                                            hint:(SentryHint *)hint
{
    SentryEvent *event = untypedEvent;
    return [self sendEvent:event
                      withScope:scope
         alwaysAttachStacktrace:alwaysAttachStacktrace
                   isFatalEvent:NO
        additionalEnvelopeItems:@[]
                           hint:hint];
}

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))sendEvent:(SENTRY_SWIFT_MIGRATION_ID(
                                                     SentryEvent))untypedEvent
                                       withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                          alwaysAttachStacktrace:(BOOL)alwaysAttachStacktrace
                                    isFatalEvent:(BOOL)isFatalEvent
{
    SentryEvent *event = untypedEvent;
    SentryHint *hint = [[SentryHint alloc] init];
    return [self sendEvent:event
                      withScope:scope
         alwaysAttachStacktrace:alwaysAttachStacktrace
                   isFatalEvent:isFatalEvent
        additionalEnvelopeItems:@[]
                           hint:hint];
}

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))sendEvent:(SENTRY_SWIFT_MIGRATION_ID(
                                                     SentryEvent))untypedEvent
                                       withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                          alwaysAttachStacktrace:(BOOL)alwaysAttachStacktrace
                                    isFatalEvent:(BOOL)isFatalEvent
                                            hint:(SentryHint *)hint
{
    SentryEvent *event = untypedEvent;
    return [self sendEvent:event
                      withScope:scope
         alwaysAttachStacktrace:alwaysAttachStacktrace
                   isFatalEvent:isFatalEvent
        additionalEnvelopeItems:@[]
                           hint:hint];
}

- (SENTRY_SWIFT_MIGRATION_ID(
    SentryId))sendEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))untypedEvent
                  withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
     alwaysAttachStacktrace:(BOOL)alwaysAttachStacktrace
               isFatalEvent:(BOOL)isFatalEvent
    additionalEnvelopeItems:(NSArray<SentryEnvelopeItem *> *)additionalEnvelopeItems
{
    SentryEvent *event = untypedEvent;
    SentryHint *hint = [[SentryHint alloc] init];
    return [self sendEvent:event
                      withScope:scope
         alwaysAttachStacktrace:alwaysAttachStacktrace
                   isFatalEvent:isFatalEvent
        additionalEnvelopeItems:additionalEnvelopeItems
                           hint:hint];
}

- (SENTRY_SWIFT_MIGRATION_ID(
    SentryId))sendEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))untypedEvent
                  withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
     alwaysAttachStacktrace:(BOOL)alwaysAttachStacktrace
               isFatalEvent:(BOOL)isFatalEvent
    additionalEnvelopeItems:(NSArray<SentryEnvelopeItem *> *)additionalEnvelopeItems
                       hint:(SentryHint *)hint
{
    SentryEvent *event = untypedEvent;
    BOOL isFromPreviousProcess = isFatalEvent || event.isFromPreviousProcess;
    [self populateHintAttachments:hint scope:scope isFromPreviousProcess:isFromPreviousProcess];
    hint.attachments
        = (NSArray<SentryAttachment *> *)[self processAttachmentsForEvent:event
                                                              attachments:hint.attachments];
    SentryEvent *preparedEvent = [self prepareEvent:event
                                          withScope:scope
                             alwaysAttachStacktrace:alwaysAttachStacktrace
                                       isFatalEvent:isFatalEvent
                                               hint:hint];

    if (preparedEvent == nil) {
        return SentryId.empty;
    }

    SentryTraceContext *traceContext = [self
        getTraceStateWithEvent:event
                     withScope:scope
                  currentScope:isFromPreviousProcess ? nil : [self.currentScopeStorage scope]];

    [self.transportAdapter sendEvent:preparedEvent
                        traceContext:traceContext
                         attachments:hint.attachments
             additionalEnvelopeItems:additionalEnvelopeItems];

    return preparedEvent.eventId;
}

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))sendEvent:(SENTRY_SWIFT_MIGRATION_ID(
                                                     SentryEvent))untypedEvent
                                     withSession:(nullable SentrySession *)session
                                       withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
{
    SentryEvent *event = untypedEvent;
    SentryHint *hint = [[SentryHint alloc] init];
    [self populateHintAttachments:hint
                            scope:scope
            isFromPreviousProcess:event.isFatalEvent || event.isFromPreviousProcess];
    hint.attachments
        = (NSArray<SentryAttachment *> *)[self processAttachmentsForEvent:event
                                                              attachments:hint.attachments];
    return [self sendEvent:event withSession:session withScope:scope hint:hint];
}

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))sendEvent:(SENTRY_SWIFT_MIGRATION_ID(
                                                     SentryEvent))untypedEvent
                                     withSession:(nullable SentrySession *)session
                                       withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                                            hint:(SentryHint *)hint
{
    SentryEvent *event = untypedEvent;
    if (event == nil) {
        return SentryId.empty;
    }

    NSArray<SentryAttachment *> *attachments = hint.attachments;

    if (event.isFatalEvent && event.context[@"replay"] &&
        [event.context[@"replay"] isKindOfClass:NSDictionary.class]) {
        NSDictionary *replay = event.context[@"replay"];
        ((SentryScope *)scope).replayId = replay[@"replay_id"];
    }

    SentryTraceContext *traceContext =
        [self getTraceStateWithEvent:event
                           withScope:scope
                        currentScope:(event.isFatalEvent || event.isFromPreviousProcess)
                ? nil
                : [self.currentScopeStorage scope]];

    if (session == nil) {
        [self.transportAdapter sendEvent:event traceContext:traceContext attachments:attachments];
        return event.eventId;
    }

    SentrySession *nonnullSession = SENTRY_UNWRAP_NULLABLE(SentrySession, session);

    if (nonnullSession.releaseName == nil || [nonnullSession.releaseName length] == 0) {
        SENTRY_LOG_DEBUG(DropSessionLogMessage);

        [self.transportAdapter sendEvent:event traceContext:traceContext attachments:attachments];
        return event.eventId;
    }

    [self.transportAdapter sendEvent:event
                         withSession:nonnullSession
                        traceContext:traceContext
                         attachments:attachments];

    return event.eventId;
}

@end

NS_ASSUME_NONNULL_END
