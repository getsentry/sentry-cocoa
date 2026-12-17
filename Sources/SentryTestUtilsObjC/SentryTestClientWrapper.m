#import "SentryTestClientWrapper.h"

#import "SentryClient+Private.h"
#import "SentrySwift.h"

#import "Wrappers/SentryClient+PrivateWrapper.h"

@implementation SentryTestClientWrapper

- (instancetype)initWithOptions:(NSObject *)options
                   dateProvider:(id)dateProvider
               transportAdapter:(id)transportAdapter
                    fileManager:(id)fileManager
                threadInspector:(id)threadInspector
             debugImageProvider:(id)debugImageProvider
                         random:(id)random
                         locale:(NSLocale *)locale
                       timezone:(NSTimeZone *)timezone
           eventContextEnricher:(id)eventContextEnricher
               binaryImageCache:(id)binaryImageCache
           dispatchQueueWrapper:(id)dispatchQueueWrapper
{
    return [super initWithOptions:options
                     dateProvider:dateProvider
                 transportAdapter:transportAdapter
                      fileManager:fileManager
                  threadInspector:threadInspector
               debugImageProvider:debugImageProvider
                           random:random
                           locale:locale
                         timezone:timezone
             eventContextEnricher:eventContextEnricher
                 binaryImageCache:binaryImageCache
             dispatchQueueWrapper:dispatchQueueWrapper];
}

- (void)captureSession:(SentrySession *)session
{
    [self wrapper_captureSession:session];
}

- (void)wrapper_captureSession:(id)session
{
    // Intentionally empty: Swift TestClient overrides this SwiftPM-compatible bridge method
    // to record the invocation without capturing a real session.
}

- (SENTRY_SWIFT_MIGRATION_ID(
    SentryId))captureEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))untypedEvent
                  withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
    additionalEnvelopeItems:(NSArray<SentryEnvelopeItem *> *)additionalEnvelopeItems
{
    SentryEvent *event = untypedEvent;
    return [self wrapper_captureEvent:event
                            withScope:scope
              additionalEnvelopeItems:additionalEnvelopeItems];
}

- (SENTRY_SWIFT_MIGRATION_ID(
    SentryId))wrapper_captureEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))untypedEvent
                         withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
           additionalEnvelopeItems:(NSArray *)additionalEnvelopeItems
{
    SentryEvent *event = untypedEvent;
    // Return only the event ID: Swift TestClient overrides this SwiftPM-compatible bridge method
    // to record the invocation without capturing a real event.
    return event.eventId;
}

- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureEvent:(SENTRY_SWIFT_MIGRATION_ID(
                                                        SentryEvent))untypedEvent
                                          withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                                               hint:(SentryHint *_Nullable)hint
{
    SentryEvent *event = untypedEvent;
    return [self wrapper_captureEvent:event withScope:scope hint:hint];
}

- (SENTRY_SWIFT_MIGRATION_ID(
    SentryId))wrapper_captureEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))untypedEvent
                         withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                              hint:(id _Nullable)hint
{
    SentryEvent *event = untypedEvent;
    return event.eventId;
}

- (SENTRY_SWIFT_MIGRATION_ID(
    SentryId))captureFatalEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))untypedEvent
                    withSession:(SentrySession *)session
                      withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
{
    SentryEvent *event = untypedEvent;
    return [self wrapper_captureFatalEvent:event withSession:session withScope:scope];
}

- (SENTRY_SWIFT_MIGRATION_ID(
    SentryId))wrapper_captureFatalEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))untypedEvent
                            withSession:(id)session
                              withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
{
    SentryEvent *event = untypedEvent;
    // Return only the event ID: Swift TestClient overrides this SwiftPM-compatible bridge method
    // to record the invocation without capturing a real fatal event or session.
    return event.eventId;
}

- (void)captureFeedback:(SentryFeedback *)feedback
              withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
{
    [self wrapper_captureFeedback:feedback withScope:scope];
}

- (void)wrapper_captureFeedback:(id)feedback withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
{
    // Intentionally empty: Swift TestClient overrides this SwiftPM-compatible bridge method
    // to record the invocation without capturing real feedback.
}

- (void)captureEnvelope:(SentryEnvelope *)envelope
{
    [self wrapper_captureEnvelope:envelope];
}

- (void)saveCrashTransaction:(SENTRY_SWIFT_MIGRATION_ID(SentryTransaction))transaction
                   withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
{
    [self wrapper_saveCrashTransaction:transaction withScope:scope];
}

- (void)wrapper_saveCrashTransaction:(SENTRY_SWIFT_MIGRATION_ID(SentryTransaction))transaction
                           withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
{
    // Intentionally empty: Swift TestClient overrides this SwiftPM-compatible bridge method
    // to record the invocation without storing a real crash transaction.
}

- (void)wrapper_captureEnvelope:(id)envelope
{
    // Intentionally empty: Swift TestClient overrides this SwiftPM-compatible bridge method
    // to record the invocation without sending a real envelope.
}

- (void)storeEnvelope:(SentryEnvelope *)envelope
{
    [self wrapper_storeEnvelope:envelope];
}

- (void)wrapper_storeEnvelope:(id)envelope
{
    // Intentionally empty: Swift TestClient overrides this SwiftPM-compatible bridge method
    // to record the invocation without writing an envelope to disk.
}

- (void)recordLostEvent:(SentryDataCategory)category reason:(SentryDiscardReason)reason
{
    [self wrapper_recordLostEvent:category reason:reason];
}

- (void)wrapper_recordLostEvent:(NSUInteger)category reason:(NSUInteger)reason
{
    // Intentionally empty: Swift TestClient overrides this SwiftPM-compatible bridge method
    // to record the invocation without updating real client reports.
}

- (void)recordLostEvent:(SentryDataCategory)category
                 reason:(SentryDiscardReason)reason
               quantity:(NSUInteger)quantity
{
    [self wrapper_recordLostEvent:category reason:reason quantity:quantity];
}

- (void)wrapper_recordLostEvent:(NSUInteger)category
                         reason:(NSUInteger)reason
                       quantity:(NSUInteger)quantity
{
    // Intentionally empty: Swift TestClient overrides this SwiftPM-compatible bridge method
    // to record the invocation and quantity without updating real client reports.
}

@end
