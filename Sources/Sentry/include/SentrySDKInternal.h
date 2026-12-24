#if __has_include(<Sentry/Sentry.h>)
#    import <Sentry/SentryDefines.h>
#elif __has_include(<SentryWithoutUIKit/Sentry.h>)
#    import <SentryWithoutUIKit/SentryDefines.h>
#else
#    import <SentryDefines.h>
#endif
#import SENTRY_HEADER(SentryProfilingConditionals)
#import "SentryOptionsObjC.h"

@class SentryFeedback;
@class SentryFeedbackAPI;
@class SentryLogger;
@class UIView;

NS_ASSUME_NONNULL_BEGIN

/**
 * The internal implementation of SentrySDK.
 * This class is used internally by the Swift wrapper.
 */
@interface SentrySDKInternal : NSObject
SENTRY_NO_INIT

/**
 * The current active transaction or span bound to the scope.
 */
@property (nullable, class, nonatomic, readonly) SENTRY_SWIFT_MIGRATION_ID(SentrySpan) span;

/**
 * Indicates whether the SentrySDK is enabled.
 */
@property (class, nonatomic, readonly) BOOL isEnabled;

/**
 * Inits and configures Sentry (SentryHub, SentryClient) and sets up all integrations. Make sure to
 * set a valid DSN.
 *
 * @discussion Call this method on the main thread. When calling it from a background thread, the
 * SDK starts on the main thread async.
 *
 * If @c start is called again without @c close in between, the SDK logs a warning and still
 * reinitializes. Reinitialization is unsupported and may lead to undefined behavior.
 */
+ (void)startWithOptions:(SentryOptionsObjC *)options NS_SWIFT_NAME(start(options:));

/**
 * Captures a manually created event and sends it to Sentry.
 * @param event The event to send to Sentry.
 * @return The @c SentryId of the event or @c SentryId.empty if the event is not sent.
 *
 */
+ (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
    NS_SWIFT_NAME(capture(event:));

/**
 * Captures a manually created event and sends it to Sentry. Only the data in this scope object will
 * be added to the event. The global scope will be ignored.
 * @param event The event to send to Sentry.
 * @param scope The scope containing event metadata.
 * @return The @c SentryId of the event or @c SentryId.empty if the event is not sent.
 *
 */
+ (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
                                          withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
    NS_SWIFT_NAME(capture(event:scope:));

/**
 * Captures a manually created event and sends it to Sentry. Maintains the global scope but mutates
 * scope data for only this call.
 * @param event The event to send to Sentry.
 * @param block The block mutating the scope only for this call.
 * @return The @c SentryId of the event or @c SentryId.empty if the event is not sent.
 *
 */
+ (SENTRY_SWIFT_MIGRATION_ID(
    SentryId))captureEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
            withScopeBlock:(void (^)(SENTRY_SWIFT_MIGRATION_ID(SentryScope)scope))block
    NS_SWIFT_NAME(capture(event:scopeBlockObject:));

/**
 * Creates a transaction, binds it to the hub and returns the instance.
 * @param name The transaction name.
 * @param operation Short code identifying the type of operation the span is measuring.
 * @return The created transaction.
 */
+ (SENTRY_SWIFT_MIGRATION_ID(SentrySpan))startTransactionWithName:(NSString *)name
                                                        operation:(NSString *)operation
    NS_SWIFT_NAME(startTransaction(name:operation:));

/**
 * Creates a transaction, binds it to the hub and returns the instance.
 * @param name The transaction name.
 * @param operation Short code identifying the type of operation the span is measuring.
 * @param bindToScope Indicates whether the SDK should bind the new transaction to the scope.
 * @return The created transaction.
 */
+ (SENTRY_SWIFT_MIGRATION_ID(SentrySpan))startTransactionWithName:(NSString *)name
                                                        operation:(NSString *)operation
                                                      bindToScope:(BOOL)bindToScope
    NS_SWIFT_NAME(startTransaction(name:operation:bindToScope:));

/**
 * Creates a transaction, binds it to the hub and returns the instance.
 * @param transactionContext The transaction context.
 * @return The created transaction.
 */
+ (SENTRY_SWIFT_MIGRATION_ID(SentrySpan))startTransactionWithContext:
    (SENTRY_SWIFT_MIGRATION_ID(SentryTransactionContext))transactionContext
    NS_SWIFT_NAME(startTransaction(transactionContext:));

/**
 * Creates a transaction, binds it to the hub and returns the instance.
 * @param transactionContext The transaction context.
 * @param bindToScope Indicates whether the SDK should bind the new transaction to the scope.
 * @return The created transaction.
 */
+ (SENTRY_SWIFT_MIGRATION_ID(SentrySpan))startTransactionWithContext:
                                             (SENTRY_SWIFT_MIGRATION_ID(
                                                 SentryTransactionContext))transactionContext
                                                         bindToScope:(BOOL)bindToScope
    NS_SWIFT_NAME(startTransaction(transactionContext:bindToScope:));

/**
 * Creates a transaction, binds it to the hub and returns the instance.
 * @param transactionContext The transaction context.
 * @param bindToScope Indicates whether the SDK should bind the new transaction to the scope.
 * @param customSamplingContext Additional information about the sampling context.
 * @return The created transaction.
 */
+ (SENTRY_SWIFT_MIGRATION_ID(
    SentrySpan))startTransactionWithContext:
                    (SENTRY_SWIFT_MIGRATION_ID(SentryTransactionContext))transactionContext
                                bindToScope:(BOOL)bindToScope
                      customSamplingContext:(NSDictionary<NSString *, id> *)customSamplingContext
    NS_SWIFT_NAME(startTransaction(transactionContext:bindToScope:customSamplingContext:));

/**
 * Creates a transaction, binds it to the hub and returns the instance.
 * @param transactionContext The transaction context.
 * @param customSamplingContext Additional information about the sampling context.
 * @return The created transaction.
 */
+ (SENTRY_SWIFT_MIGRATION_ID(
    SentrySpan))startTransactionWithContext:
                    (SENTRY_SWIFT_MIGRATION_ID(SentryTransactionContext))transactionContext
                      customSamplingContext:(NSDictionary<NSString *, id> *)customSamplingContext
    NS_SWIFT_NAME(startTransaction(transactionContext:customSamplingContext:));

/**
 * Captures an error event and sends it to Sentry.
 * @param error The error to send to Sentry.
 * @return The @c SentryId of the event or @c SentryId.empty if the event is not sent.
 *
 */
+ (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureError:(NSError *)error
    NS_SWIFT_NAME(captureErrorObject(_:));

/**
 * Captures an error event and sends it to Sentry. Only the data in this scope object will be added
 * to the event. The global scope will be ignored.
 * @param error The error to send to Sentry.
 * @param scope The scope containing event metadata.
 * @return The @c SentryId of the event or @c SentryId.empty if the event is not sent.
 *
 */
+ (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureError:(NSError *)error
                                          withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
    NS_SWIFT_NAME(capture(error:scope:));

/**
 * Captures an error event and sends it to Sentry. Maintains the global scope but mutates scope data
 * for only this call.
 * @param error The error to send to Sentry.
 * @param block The block mutating the scope only for this call.
 * @return The @c SentryId of the event or @c SentryId.empty if the event is not sent.
 *
 */
+ (SENTRY_SWIFT_MIGRATION_ID(
    SentryId))captureError:(NSError *)error
            withScopeBlock:(void (^)(SENTRY_SWIFT_MIGRATION_ID(SentryScope)scope))block
    NS_SWIFT_NAME(capture(error:scopeBlockObject:));

/**
 * Captures an exception event and sends it to Sentry.
 * @param exception The exception to send to Sentry.
 * @return The @c SentryId of the event or @c SentryId.empty if the event is not sent.
 *
 */
+ (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureException:(NSException *)exception
    NS_SWIFT_NAME(captureExceptionObject(_:));

/**
 * Captures an exception event and sends it to Sentry. Only the data in this scope object will be
 * added to the event. The global scope will be ignored.
 * @param exception The exception to send to Sentry.
 * @param scope The scope containing event metadata.
 * @return The @c SentryId of the event or @c SentryId.empty if the event is not sent.
 *
 */
+ (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureException:(NSException *)exception
                                              withScope:
                                                  (SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
    NS_SWIFT_NAME(capture(exception:scope:));

/**
 * Captures an exception event and sends it to Sentry. Maintains the global scope but mutates scope
 * data for only this call.
 * @param exception The exception to send to Sentry.
 * @param block The block mutating the scope only for this call.
 * @return The @c SentryId of the event or @c SentryId.empty if the event is not sent.
 *
 */
+ (SENTRY_SWIFT_MIGRATION_ID(
    SentryId))captureException:(NSException *)exception
                withScopeBlock:(void (^)(SENTRY_SWIFT_MIGRATION_ID(SentryScope)scope))block
    NS_SWIFT_NAME(capture(exception:scopeBlockObject:));

/**
 * Captures a message event and sends it to Sentry.
 * @param message The message to send to Sentry.
 * @return The @c SentryId of the event or @c SentryId.empty if the event is not sent.
 *
 */
+ (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureMessage:(NSString *)message
    NS_SWIFT_NAME(captureMessageObject(_:));

/**
 * Captures a message event and sends it to Sentry. Only the data in this scope object will be added
 * to the event. The global scope will be ignored.
 * @param message The message to send to Sentry.
 * @param scope The scope containing event metadata.
 * @return The @c SentryId of the event or @c SentryId.empty if the event is not sent.
 *
 */
+ (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureMessage:(NSString *)message
                                            withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
    NS_SWIFT_NAME(capture(message:scope:));

/**
 * Captures a message event and sends it to Sentry. Maintains the global scope but mutates scope
 * data for only this call.
 * @param message The message to send to Sentry.
 * @param block The block mutating the scope only for this call.
 * @return The @c SentryId of the event or @c SentryId.empty if the event is not sent.
 *
 */
+ (SENTRY_SWIFT_MIGRATION_ID(
    SentryId))captureMessage:(NSString *)message
              withScopeBlock:(void (^)(SENTRY_SWIFT_MIGRATION_ID(SentryScope)scope))block
    NS_SWIFT_NAME(capture(message:scopeBlockObject:));

/**
 * Captures a manually created event and sends it to Sentry with a user-provided hint.
 * @param event The event to send to Sentry.
 * @param scope The scope containing event metadata.
 * @param hint The hint providing additional context for callbacks.
 * @return The @c SentryId of the event or @c SentryId.empty if the event is not sent.
 */
+ (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureEvent:(SENTRY_SWIFT_MIGRATION_ID(SentryEvent))event
                                          withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                                               hint:(SENTRY_SWIFT_MIGRATION_ID(SentryHint))hint
    NS_SWIFT_NAME(capture(event:scope:hint:));

/**
 * Captures an error event and sends it to Sentry with a user-provided hint.
 * @param error The error to send to Sentry.
 * @param scope The scope containing event metadata.
 * @param hint The hint providing additional context for callbacks.
 * @return The @c SentryId of the event or @c SentryId.empty if the event is not sent.
 */
+ (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureError:(NSError *)error
                                          withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                                               hint:(SENTRY_SWIFT_MIGRATION_ID(SentryHint))hint
    NS_SWIFT_NAME(capture(error:scope:hint:));

/**
 * Captures an exception event and sends it to Sentry with a user-provided hint.
 * @param exception The exception to send to Sentry.
 * @param scope The scope containing event metadata.
 * @param hint The hint providing additional context for callbacks.
 * @return The @c SentryId of the event or @c SentryId.empty if the event is not sent.
 */
+ (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureException:(NSException *)exception
                                              withScope:(SENTRY_SWIFT_MIGRATION_ID(
                                                            SentryScope))scope
                                                   hint:(SENTRY_SWIFT_MIGRATION_ID(SentryHint))hint
    NS_SWIFT_NAME(capture(exception:scope:hint:));

/**
 * Captures a message event and sends it to Sentry with a user-provided hint.
 * @param message The message to send to Sentry.
 * @param scope The scope containing event metadata.
 * @param hint The hint providing additional context for callbacks.
 * @return The @c SentryId of the event or @c SentryId.empty if the event is not sent.
 */
+ (SENTRY_SWIFT_MIGRATION_ID(SentryId))captureMessage:(NSString *)message
                                            withScope:(SENTRY_SWIFT_MIGRATION_ID(SentryScope))scope
                                                 hint:(SENTRY_SWIFT_MIGRATION_ID(SentryHint))hint
    NS_SWIFT_NAME(capture(message:scope:hint:));

#if TARGET_OS_IOS && SENTRY_HAS_UIKIT

@property (nonatomic, class, readonly) SentryFeedbackAPI *feedback;

#endif // TARGET_OS_IOS && SENTRY_HAS_UIKIT

/**
 * Adds a Breadcrumb to the current Scope of the current Hub. If the total number of breadcrumbs
 * exceeds the @c SentryOptions.maxBreadcrumbs  the SDK removes the oldest breadcrumb.
 * @param crumb The Breadcrumb to add to the current Scope of the current Hub.
 */
+ (void)addBreadcrumb:(SENTRY_SWIFT_MIGRATION_ID(SentryBreadcrumb))crumb
    NS_SWIFT_NAME(addBreadcrumb(_:));

+ (void)addBreadcrumb:(SENTRY_SWIFT_MIGRATION_ID(SentryBreadcrumb))crumb
             withHint:(SENTRY_SWIFT_MIGRATION_ID(SentryHint)_Nullable)hint
    NS_SWIFT_NAME(add(_:withHint:));

/**
 * Use this method to modify the current Scope of the current Hub. The SDK uses the Scope to attach
 * contextual data to events.
 * @param callback The callback for configuring the current Scope of the current Hub.
 */
+ (void)configureScope:(void (^)(SENTRY_SWIFT_MIGRATION_ID(SentryScope)scope))callback
    NS_SWIFT_NAME(configureScopeObject(_:));

/**
 * Returns the crash status of the last program execution.
 *
 * Before the SDK finishes initializing the crash reporter, this property returns
 * @c SentryLastRunStatusUnknown. After initialization it returns either
 * @c SentryLastRunStatusDidCrash or @c SentryLastRunStatusDidNotCrash.
 */
@property (nonatomic, class, readonly) NSInteger lastRunStatus;

/**
 * Checks if the SDK detected a start-up crash during SDK initialization.
 *
 * @note The SDK init waits synchronously for up to 5 seconds to flush out events if the app crashes
 * within 2 seconds after the SDK init.
 *
 * @return @c YES if the SDK detected a start-up crash and @c NO if not.
 */
@property (nonatomic, class, readonly) BOOL detectedStartUpCrash;

/**
 * Set user to the current Scope of the current Hub.
 * @param user The user to set to the current Scope.
 *
 * @note You must start the SDK before calling this method, otherwise it doesn't set the user.
 */
+ (void)setUser:(nullable SENTRY_SWIFT_MIGRATION_ID(SentryUser))user;

/**
 * Starts a new SentrySession. If there's a running @c SentrySession, it ends it before starting the
 * new one. You can use this method in combination with endSession to manually track
 * @c SentrySessions. The SDK uses SentrySession to inform Sentry about release and project
 * associated project health.
 */
+ (void)startSession;

/**
 * Ends the current @c SentrySession. You can use this method in combination with @c startSession to
 * manually track @c SentrySessions. The SDK uses SentrySession to inform Sentry about release and
 * project associated project health.
 */
+ (void)endSession;

/**
 * This forces a crash, useful to test the @c SentryCrash integration.
 *
 * @note The SDK can't report a crash when a debugger is attached. Your application needs to run
 * without a debugger attached to capture the crash and send it to Sentry the next time you launch
 * your application.
 */
+ (void)crash;

/**
 * Reports to the ongoing UIViewController transaction
 * that the screen contents are fully loaded and displayed,
 * which will create a new span.
 *
 * For more information see our documentation:
 * https://docs.sentry.io/platforms/cocoa/performance/instrumentation/automatic-instrumentation/#time-to-full-display
 */
+ (void)reportFullyDisplayed;

/**
 * Waits synchronously for the SDK to flush out all queued and cached items for up to the specified
 * timeout in seconds. If there is no internet connection, the function returns immediately. The SDK
 * doesn't dispose the client or the hub.
 * @param timeout The time to wait for the SDK to complete the flush.
 */
+ (void)flush:(NSTimeInterval)timeout NS_SWIFT_NAME(flush(timeout:));

/**
 * Closes the SDK, uninstalls all the integrations, and calls flush with
 * @c SentryOptions.shutdownTimeInterval .
 */
+ (void)close;

#if SENTRY_TARGET_PROFILING_SUPPORTED
/**
 * Start a new continuous profiling session if one is not already running.
 * @warning Continuous profiling mode is experimental and may still contain bugs.
 * @note Unlike transaction-based profiling, continuous profiling does not take into account
 * @c SentryOptions.profilesSampleRate or @c SentryOptions.profilesSampler . If either of those
 * options are set, this method does nothing.
 * @note Taking into account the above note, if @c SentryOptions.configureProfiling is not set,
 * calls to this method will always start a profile if one is not already running.
 * @note If neither @c SentryOptions.profilesSampleRate nor @c SentryOptions.profilesSampler are
 * set, and @c SentryOptions.configureProfiling is set, this method does nothing if the profiling
 * session is not sampled with respect to @c SentryOptions.profileSessionSampleRate , or if it is
 * sampled but the profiler is already running.
 * @note If neither @c SentryOptions.profilesSampleRate nor @c SentryOptions.profilesSampler are
 * set, and @c SentryOptions.configureProfiling is set, this method does nothing if
 * @c SentryOptions.profileLifecycle is set to @c trace . In this scenario, the profiler is
 * automatically started and stopped depending on whether there is an active sampled span, so it is
 * not permitted to manually start profiling.
 * @note Profiling is automatically disabled if a thread sanitizer is attached.
 * @seealso https://docs.sentry.io/platforms/apple/guides/ios/profiling/#continuous-profiling
 */
+ (void)startProfiler;

/**
 * Stop a continuous profiling session if there is one ongoing.
 * @warning Continuous profiling mode is experimental and may still contain bugs.
 * @note Does nothing if @c SentryOptions.profileLifecycle is set to @c trace .
 * @note Does not immediately stop the profiler. Profiling data is uploaded at regular timed
 * intervals; when the current interval completes, then the profiler stops and the data gathered
 * during that last interval is uploaded.
 * @note If a new call to @c startProfiler that would start the profiler is made before the last
 * interval completes, the profiler will continue running until another call to stop is made.
 * @note Profiling is automatically disabled if a thread sanitizer is attached.
 * @seealso https://docs.sentry.io/platforms/apple/guides/ios/profiling/#continuous-profiling
 */
+ (void)stopProfiler;
#endif // SENTRY_TARGET_PROFILING_SUPPORTED

@end

NS_ASSUME_NONNULL_END
