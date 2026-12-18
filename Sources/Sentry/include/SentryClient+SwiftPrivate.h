#import "SentryDefines.h"
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// The processor stays an Objective-C protocol. Its attachment arrays and event are untyped so
// this header can be imported by Swift without naming the Swift Attachment or Event classes.
// Call sites cast with as?.
@protocol SentryClientAttachmentProcessor <NSObject>

- (NSArray<SENTRY_SWIFT_MIGRATION_ID(SentryAttachment)> *)
    processAttachments:(NSArray<SENTRY_SWIFT_MIGRATION_ID(SentryAttachment)> *)attachments
              forEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
    NS_SWIFT_NAME(processAttachments(_:for:));

@end

NS_ASSUME_NONNULL_END
