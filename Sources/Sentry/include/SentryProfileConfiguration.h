#import "SentryProfilingConditionals.h"

#if SENTRY_TARGET_PROFILING_SUPPORTED

#    import "SentryCompiler.h"
#    import "SentryDefines.h"
#    import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class SentrySamplerDecision;
@class SentryProfileOptions;

/**
 * A data structure to hold in memory the options that were persisted when configuring launch
 * profiling on the previous launch's call to @c SentrySDK.startWith(options:) , and then is updated
 * from SDK start.
 * @note @c profilerSessionSampleDecision and @c profileOptions will be @c nil for continuous
 * profiling v1 (continuous profiling beta).
 */
@interface SentryProfileConfiguration : NSObject

SENTRY_NO_INIT

@property (assign, nonatomic, readonly) BOOL waitForFullDisplay;
@property (assign, nonatomic, readonly) BOOL isProfilingThisLaunch;

/**
 * Continuous profiling will respect its own sampling rate, which is computed once for each Sentry
 * session. See calls to @c sentry_reevaluateSessionSampleRate() .
 */
@property (strong, nonatomic, nullable, readonly)
    SentrySamplerDecision *profilerSessionSampleDecision;

@property (strong, nonatomic, nullable, readonly) SENTRY_SWIFT_MIGRATION_ID(SentrySamplerDecision)
    profilerSessionSampleDecisionObject NS_SWIFT_NAME(profilerSessionSampleDecision);

@property (strong, nonatomic, nullable, readonly) SentryProfileOptions *profileOptions;

- (void)reevaluateSessionSampleRate;

/** Initializer for SDK start if a configuration hasn't already been loaded for a launch profile. */
- (instancetype)initWithProfileOptions:(SentryProfileOptions *)options;

/**
 * Initializer for the session configuration after a launch profile finishes.
 * Preserves the existing session sampling decision.
 */
- (instancetype)initWithProfileOptions:(SENTRY_SWIFT_MIGRATION_ID(SentryProfileOptions))options
                       samplerDecision:(SENTRY_SWIFT_MIGRATION_ID(SentrySamplerDecision))decision;

/** Initializer for launch UI profiles (aka continuous V2). */
- (instancetype)initContinuousProfilingV2WaitingForFullDisplay:(BOOL)shouldWaitForFullDisplay
                                               samplerDecision:(SENTRY_SWIFT_MIGRATION_ID(
                                                                   SentrySamplerDecision))decision
                                                profileOptions:(SENTRY_SWIFT_MIGRATION_ID(
                                                                   SentryProfileOptions))options;

@end

SENTRY_EXTERN_C_BEGIN

SENTRY_EXTERN SentryProfileConfiguration *_Nullable sentry_getProfileConfiguration(void);
SENTRY_EXTERN void sentry_setProfileConfiguration(
    SentryProfileConfiguration *_Nullable configuration);
SENTRY_EXTERN void sentry_reevaluateSessionSampleRate(void);

SENTRY_EXTERN_C_END

NS_ASSUME_NONNULL_END

#endif // SENTRY_TARGET_PROFILING_SUPPORTED
