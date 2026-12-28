#import <Foundation/Foundation.h>
#if !__has_include(<SentryObjC/SentryObjCDefines.h>)
#    import "SentryObjCDefines.h"
#else
#    import <SentryObjC/SentryObjCDefines.h>
#endif

@class SentryObjCId;
@class SentryObjCSpanId;
@class SentryObjCOptions;
@class SentryObjCInternalSdkApi;
@class SentryObjCInternalDebugApi;
@class SentryObjCInternalBreadcrumbApi;
@class SentryObjCInternalUserApi;
@class SentryObjCInternalEnvelopeApi;
@class SentryObjCInternalScopeApi;
@class SentryObjCInternalSerializerApi;
@class SentryObjCInternalSwizzleApi;
@class SentryObjCInternalAppStartApi;
#if SENTRY_OBJC_HAS_UIKIT
@class SentryObjCInternalPerformanceApi;
@class SentryObjCInternalScreenApi;
@class SentryObjCInternalScreenshotApi;
@class SentryObjCInternalViewHierarchyApi;
#endif
#if SENTRY_OBJC_REPLAY_SUPPORTED
@class SentryObjCInternalReplayApi;
#endif
#if SENTRY_OBJC_PROFILING_SUPPORTED
@class SentryObjCInternalProfilingApi;
#endif

NS_ASSUME_NONNULL_BEGIN

/// APIs intended for Sentry hybrid SDKs (React Native, Flutter, .NET, Unity).
///
/// These methods are public for consumption by wrapper SDKs that bridge
/// between native and managed runtimes. They may change, be renamed,
/// or be removed in any minor release without prior deprecation.
///
/// App developers: prefer the standard @c SentryObjCSDK API surface instead.
@interface SentryObjCInternalApi : NSObject
SENTRY_NO_INIT

/// SDK metadata and configuration.
@property (nonatomic, readonly) SentryObjCInternalSdkApi *sdk;

/// Debug image access for symbolication.
@property (nonatomic, readonly) SentryObjCInternalDebugApi *debug;

/// Breadcrumb creation from dictionary representation.
@property (nonatomic, readonly) SentryObjCInternalBreadcrumbApi *breadcrumbs;

/// User creation from dictionary representation.
@property (nonatomic, readonly) SentryObjCInternalUserApi *user;

/// Envelope store, capture, and deserialization.
@property (nonatomic, readonly) SentryObjCInternalEnvelopeApi *envelope;

/// Current scope contexts in event wire format.
@property (nonatomic, readonly) SentryObjCInternalScopeApi *scope;

/// Serializer for events
@property (nonatomic, readonly) SentryObjCInternalSerializerApi *serializer;

/// Method swizzling.
@property (nonatomic, readonly) SentryObjCInternalSwizzleApi *swizzle;

/// App start measurement.
@property (nonatomic, readonly) SentryObjCInternalAppStartApi *appStart;

#if SENTRY_OBJC_HAS_UIKIT
/// Frame tracking performance metrics.
@property (nonatomic, readonly) SentryObjCInternalPerformanceApi *performance;

/// Screen name tracking.
@property (nonatomic, readonly) SentryObjCInternalScreenApi *screen;

/// Screenshot capture.
@property (nonatomic, readonly) SentryObjCInternalScreenshotApi *screenshot;

/// View hierarchy capture.
@property (nonatomic, readonly) SentryObjCInternalViewHierarchyApi *viewHierarchy;
#endif

#if SENTRY_OBJC_REPLAY_SUPPORTED
/// Session replay.
@property (nonatomic, readonly) SentryObjCInternalReplayApi *replay;
#endif

#if SENTRY_OBJC_PROFILING_SUPPORTED
/// Profiling.
@property (nonatomic, readonly) SentryObjCInternalProfilingApi *profiling;
#endif

/// Sets the current trace and span on the scope's propagation context.
///
/// Clears a sampling decision set earlier with @c setTrace:spanId:sampled:sampleRand:.
- (void)setTrace:(SentryObjCId *)traceId spanId:(SentryObjCSpanId *)spanId;

/// Sets the current trace and span on the scope's propagation context, together with the sampling
/// decision the hybrid SDK made for the trace.
///
/// The SDK propagates the decision in the @c sentry-trace header and the sample rand in the
/// dynamic sampling context, so that downstream services sample the trace consistently.
///
/// @param traceId The id of the trace.
/// @param spanId The id of the span that acts as the parent of data captured without an active
/// span.
/// @param sampled A boolean with the sampling decision already made for the trace. With @c nil,
/// the @c sentry-trace header carries no sampled flag, same as @c setTrace:spanId:, so the
/// downstream service decides.
/// @param sampleRand A double in the range [0, 1) with the random value used to make the sampling
/// decision. The SDK ignores values outside of that range.
- (void)setTrace:(SentryObjCId *)traceId
          spanId:(SentryObjCSpanId *)spanId
         sampled:(nullable NSNumber *)sampled
      sampleRand:(nullable NSNumber *)sampleRand;

/// Sets a custom log output handler for SDK log messages.
- (void)setLogOutput:(void (^_Nullable)(NSString *))output;

/// Tells the crash reporter to ignore the next signal on the calling thread.
- (void)ignoreNextSignal:(int)signum;

/// Returns the current SDK options, or a default instance if the SDK has not been started.
@property (nonatomic, readonly) SentryObjCOptions *options;

/// Creates SDK options from a dictionary representation.
- (nullable SentryObjCOptions *)optionsFromDictionary:(NSDictionary<NSString *, id> *)dictionary
                                                error:(NSError *_Nullable *_Nullable)error;

@end

NS_ASSUME_NONNULL_END
