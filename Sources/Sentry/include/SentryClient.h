#if __has_include(<Sentry/Sentry.h>)
#    import <Sentry/SentryDefines.h>
#elif __has_include(<SentryWithoutUIKit/Sentry.h>)
#    import <SentryWithoutUIKit/SentryDefines.h>
#else
#    import <SentryDefines.h>
#endif
#import "SentryOptionsObjC.h"

@class SentryFeedback;
@class SentryOptions;
@class SentryTransaction;

NS_ASSUME_NONNULL_BEGIN

@interface SentryClientInternal : NSObject
SENTRY_NO_INIT

@property (nonatomic, assign, readonly) BOOL isEnabled;

@property (nonatomic, strong) SentryOptions *options;

- (void)setOptionsInternal:(SentryOptionsObjC *)optionsInternal;

- (SentryOptionsObjC *)getOptions;

/**
 * Initializes a @c SentryClient. Pass in a dictionary of options.
 * @param options Options dictionary
 * @return An initialized @c SentryClient or @c nil if an error occurred.
 */
- (_Nullable instancetype)initWithOptions:(SentryOptionsObjC *)options;

@end

@interface SentryClientInternal (EventCapture)

/**
 * Captures a manually created event and sends it to Sentry.
 * @param event The event to send to Sentry.
 * @return The @c SentryId of the event or @c SentryId.empty if the event is not sent.
 */
- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
    NS_SWIFT_NAME(capture(event:));

/**
 * Captures a manually created event and sends it to Sentry.
 * @param event The event to send to Sentry.
 * @param scope The scope containing event metadata.
 * @return The @c SentryId of the event or @c SentryId.empty if the event is not sent.
 */
- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
                                          withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
    NS_SWIFT_NAME(capture(event:scope:));

/**
 * Captures an error event and sends it to Sentry.
 * @param error The error to send to Sentry.
 * @return The @c SentryId of the event or @c SentryId.empty if the event is not sent.
 */
- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureError:(NSError *)error
    NS_SWIFT_NAME(captureErrorObject(_:));

/**
 * Captures an error event and sends it to Sentry.
 * @param error The error to send to Sentry.
 * @param scope The scope containing event metadata.
 * @return The @c SentryId of the event or @c SentryId.empty if the event is not sent.
 */
- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureError:(NSError *)error
                                          withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
    NS_SWIFT_NAME(capture(error:scope:));

/**
 * Captures an exception event and sends it to Sentry.
 * @param exception The exception to send to Sentry.
 * @return The @c SentryId of the event or @c SentryId.empty if the event is not sent.
 */
- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureException:(NSException *)exception
    NS_SWIFT_NAME(captureExceptionObject(_:));

/**
 * Captures an exception event and sends it to Sentry.
 * @param exception The exception to send to Sentry.
 * @param scope The scope containing event metadata.
 * @return The @c SentryId of the event or @c SentryId.empty if the event is not sent.
 */
- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureException:(NSException *)exception
                                              withScope:
                                                  (SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
    NS_SWIFT_NAME(capture(exception:scope:));

/**
 * Captures a message event and sends it to Sentry.
 * @param message The message to send to Sentry.
 * @return The @c SentryId of the event or @c SentryId.empty if the event is not sent.
 */
- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureMessage:(NSString *)message
    NS_SWIFT_NAME(captureMessageObject(_:));

/**
 * Captures a message event and sends it to Sentry.
 * @param message The message to send to Sentry.
 * @param scope The scope containing event metadata.
 * @return The @c SentryId of the event or @c SentryId.empty if the event is not sent.
 */
- (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureMessage:(NSString *)message
                                            withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
    NS_SWIFT_NAME(capture(message:scope:));

@end

@interface SentryClientInternal ()

/**
 * Captures a new-style user feedback and sends it to Sentry.
 * @param feedback The user feedback to send to Sentry.
 * @param scope The current scope from which to gather contextual information.
 */
- (void)captureFeedback:(SentryFeedback *)feedback
              withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
    NS_SWIFT_NAME(capture(feedback:scope:));

/**
 * Waits synchronously for the SDK to flush out all queued and cached items for up to the specified
 * timeout in seconds. If there is no internet connection, the function returns immediately. The SDK
 * doesn't dispose the client or the hub.
 * @param timeout The time to wait for the SDK to complete the flush.
 */
- (void)flush:(NSTimeInterval)timeout NS_SWIFT_NAME(flush(timeout:));

/**
 * Disables the client and calls flush with @c SentryOptions.shutdownTimeInterval .
 */
- (void)close;

/**
 * Disables the client and calls flush with the specified timeout.
 * @param timeout The time to wait for the SDK to complete the flush.
 */
- (void)closeWithTimeout:(NSTimeInterval)timeout NS_SWIFT_NAME(close(timeout:));

@end

NS_ASSUME_NONNULL_END
