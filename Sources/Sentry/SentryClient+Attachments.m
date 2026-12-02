#import "SentryClient+Attachments.h"
#import "SentrySwift.h"

NS_ASSUME_NONNULL_BEGIN

@interface SentryClientInternal ()

- (SentryCurrentScopeStorage *)currentScopeStorage;

@end

@implementation SentryClientAttachmentsLinker
@end

@implementation SentryClientInternal (Attachments)

// The hint's attachments must be populated before prepareEvent runs the beforeSendWithHint
// callback, so the callback can add and remove attachments. After the callback returns, the
// hint's attachment list is authoritative and is what the SDK sends.
//
// Fatal events and other events from a previous process are captured on a later launch, so the
// scope's attachments belong to the running process and not to the one they describe. Only
// attachments the SDK captured for the event, such as crash-time screenshots, are sent with them;
// the beforeSendWithHint callback can still add more.
- (void)populateHintAttachments:(SentryHint *)hint
                          scope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
          isFromPreviousProcess:(BOOL)isFromPreviousProcess
{
    SentryScope *typedScope = scope;
    NSMutableArray<SentryAttachment *> *allAttachments =
        [NSMutableArray arrayWithArray:typedScope.crashReportAttachments];
    if (!isFromPreviousProcess) {
        [allAttachments addObjectsFromArray:typedScope.attachments];
        SentryScope *cs = [self.currentScopeStorage scope];
        if (cs != nil) {
            for (SentryAttachment *attachment in cs.attachments) {
                if ([allAttachments indexOfObjectIdenticalTo:attachment] == NSNotFound) {
                    [allAttachments addObject:attachment];
                }
            }
        }
    }
    [allAttachments addObjectsFromArray:hint.attachments];
    hint.attachments = allAttachments;
}

- (void)addAttachmentProcessor:(id)attachmentProcessor
{
    [self.attachmentProcessors addObject:(id<SentryClientAttachmentProcessor>)attachmentProcessor];
}

- (void)removeAttachmentProcessor:(id)attachmentProcessor
{
    [self.attachmentProcessors
        removeObject:(id<SentryClientAttachmentProcessor>)attachmentProcessor];
}

- (NSArray<SENTRY_SWIFT_MIGRATION_ID(SentryAttachment)> *)
    processAttachmentsForEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))untypedEvent
                   attachments:(NSArray<SENTRY_SWIFT_MIGRATION_ID(SentryAttachment)> *)attachments
{
    SentryEvent *event = untypedEvent;
    NSArray<SentryAttachment *> *typedAttachments = (NSArray<SentryAttachment *> *)attachments;
    if (self.attachmentProcessors.count == 0) {
        return (NSArray<SENTRY_SWIFT_MIGRATION_ID(SentryAttachment)> *)typedAttachments;
    }

    NSArray<SentryAttachment *> *processedAttachments = typedAttachments;

    for (id attachmentProcessor in self.attachmentProcessors) {
        // Keep chaining the processed attachments so each processor works on the output of the
        // previous one. This is necessary so each processor can add and remove attachments.
        //
        // Important: This means the order of adding processors matters and relies on the
        // initialization order of the integrations. At this point in time the attachment processors
        // are only adding attachments, therefore we can ignore this restriction for now.
        processedAttachments = (NSArray<SentryAttachment *> *)[(
            id<SentryClientAttachmentProcessor>)attachmentProcessor
            processAttachments:processedAttachments
                      forEvent:event];
    }

    return (NSArray<SENTRY_SWIFT_MIGRATION_ID(SentryAttachment)> *)processedAttachments;
}

@end

NS_ASSUME_NONNULL_END
