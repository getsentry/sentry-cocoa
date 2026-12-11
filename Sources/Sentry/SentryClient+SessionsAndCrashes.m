#import "SentryClient+SessionsAndCrashes.h"
#import "SentryEvent+Private.h"
#import "SentryInternalDefines.h"
#import "SentryLogC.h"
#import "SentrySwift.h"
#import "SentryTraceContext.h"
#import "SentryTransaction+Private.h"

NS_ASSUME_NONNULL_BEGIN

extern NSString *const DropSessionLogMessage;

@interface SentryClientInternal ()

- (SentryTransportAdapter *)transportAdapter;

- (nullable SentryTraceContext *)getTraceStateWithEvent:(SentryEvent *)event
                                              withScope:(SentryScope *)scope
                                           currentScope:(nullable SentryScope *)currentScope;

@end

@implementation SentryClientSessionsAndCrashesLinker
@end

@implementation SentryClientInternal (SessionsAndCrashes)

- (BOOL)enqueueAppHang:(nullable SentryEvent *)event
               eventId:(SentryId *)eventId
               isFatal:(BOOL)isFatal
                  hint:(nullable SENTRY_SWIFT_MIGRATION_ID(SentryHint))hintObject
               session:(nullable SENTRY_SWIFT_MIGRATION_ID(SentrySession))session
{
    if (self.isDisabled) {
        return NO;
    }

    SentryEvent *_Nullable preparedEvent = nil;
    SentryHint *_Nullable hint = hintObject;
    if (event != nil && hint != nil) {
        event.eventId = eventId;
        event.isAppHangV3 = YES;
        event.isFromPreviousProcess = YES;
        event.isFatalEvent = isFatal;
        // Freeze scope and device metadata, but do not route an inferred hang through the
        // previous-run crash callback or crashed-session handling.
        SentryScope *scope = [[SentryScope alloc] init];
        SentryHint *nonnullHint = SENTRY_UNWRAP_NULLABLE(SentryHint, hint);
        nonnullHint.attachments =
            [self processAttachmentsForEvent:SENTRY_UNWRAP_NULLABLE(SentryEvent, event)
                                 attachments:nonnullHint.attachments];
        preparedEvent = [self prepareEvent:event
                                 withScope:scope
                    alwaysAttachStacktrace:NO
                              isFatalEvent:NO
                                      hint:nonnullHint];
        preparedEvent.eventId = eventId;
    } else if (hint != nil) {
        [self recordLostEvent:SentryDataCategoryError reason:SentryDiscardReasonBeforeSend];
    }

    return !self.isDisabled &&
        [self.transportAdapter enqueueAppHang:preparedEvent
                                      session:session
                                  attachments:hint.attachments ?: @[]];
}

- (SentryId *)captureFatalEvent:(SentryEvent *)event withScope:(SentryScope *)scope
{
    SentryHint *hint = [[SentryHint alloc] init];
    return [self sendEvent:event
                     withScope:scope
        alwaysAttachStacktrace:NO
                  isFatalEvent:YES
                          hint:hint];
}

- (SentryId *)captureFatalEvent:(SentryEvent *)event
                    withSession:(SentrySession *)session
                      withScope:(SentryScope *)scope
{
    SentryHint *hint = [[SentryHint alloc] init];
    [self populateHintAttachments:hint scope:scope isFromPreviousProcess:YES];
    hint.attachments = [self processAttachmentsForEvent:event attachments:hint.attachments];
    SentryEvent *preparedEvent = [self prepareEvent:event
                                          withScope:scope
                             alwaysAttachStacktrace:NO
                                       isFatalEvent:YES
                                               hint:hint];
    return [self sendEvent:preparedEvent withSession:session withScope:scope hint:hint];
}

- (void)saveCrashTransaction:(SentryTransaction *)transaction withScope:(SentryScope *)scope
{
    // Populate the hint so beforeSendTransaction sees the same attachments as for regular
    // transactions. Attachments are only informational here because storeEvent doesn't send them.
    SentryHint *hint = [[SentryHint alloc] init];
    [self populateHintAttachments:hint scope:scope isFromPreviousProcess:NO];
    SentryEvent *preparedEvent = [self prepareEvent:transaction
                                          withScope:scope
                             alwaysAttachStacktrace:NO
                                       isFatalEvent:NO
                                               hint:hint];

    if (preparedEvent == nil) {
        return;
    }

    SentryTraceContext *traceContext = [self getTraceStateWithEvent:transaction
                                                          withScope:scope
                                                       currentScope:nil];

    [self.transportAdapter storeEvent:preparedEvent traceContext:traceContext];
}

- (SentryId *)captureEventIncrementingSessionErrorCount:(SentryEvent *)event
                                              withScope:(SentryScope *)scope
{
    SentryHint *hint = [[SentryHint alloc] init];
    return [self captureEventIncrementingSessionErrorCount:event withScope:scope hint:hint];
}

- (SentryId *)captureEventIncrementingSessionErrorCount:(SentryEvent *)event
                                              withScope:(SentryScope *)scope
                                                   hint:(SentryHint *)hint
{
    return [self captureEventIncrementingSessionErrorCount:event
                                                 withScope:scope
                                    alwaysAttachStacktrace:YES
                                                      hint:hint];
}

- (SentryId *)captureEventIncrementingSessionErrorCount:(SentryEvent *)event
                                              withScope:(SentryScope *)scope
                                 alwaysAttachStacktrace:(BOOL)alwaysAttachStacktrace
                                                   hint:(SentryHint *)hint
{
    [self populateHintAttachments:hint
                            scope:scope
            isFromPreviousProcess:event.isFromPreviousProcess];
    hint.attachments = [self processAttachmentsForEvent:event attachments:hint.attachments];
    SentryEvent *preparedEvent = [self prepareEvent:event
                                          withScope:scope
                             alwaysAttachStacktrace:alwaysAttachStacktrace
                                       isFatalEvent:NO
                                               hint:hint];

    if (preparedEvent != nil) {
        SentrySession *session = nil;
        id<SentrySessionDelegate> delegate = self.sessionDelegate;
        if (delegate != nil) {
            session = [delegate incrementSessionErrors];
        }

        return [self sendEvent:preparedEvent withSession:session withScope:scope hint:hint];
    }

    return SentryId.empty;
}

- (void)captureSession:(SentrySession *)session
{
    if (nil == session.releaseName || [session.releaseName length] == 0) {
        SENTRY_LOG_DEBUG(DropSessionLogMessage);
        return;
    }

    SentryEnvelopeItem *item = [[SentryEnvelopeItem alloc] initWithSession:session];
    SentryEnvelope *envelope = [[SentryEnvelope alloc] initWithHeader:[SentryEnvelopeHeader empty]
                                                           singleItem:item];
    [self captureEnvelope:envelope];
}

@end

NS_ASSUME_NONNULL_END
