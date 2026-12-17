#if __has_include(<Sentry/SentryDefines.h>)
#    import <Sentry/SentryDefines.h>
#else
#    import "SentryDefines.h"
#endif

NS_ASSUME_NONNULL_BEGIN
#if SENTRY_TARGET_REPLAY_SUPPORTED
@class SentryReplayOptions;

@protocol SentryViewScreenshotProvider;
@protocol SentryReplayBreadcrumbConverter;
@protocol SentryRRWebEvent;

@interface SentrySessionReplayHybridSDK : NSObject

// SentryLevel is a Swift enum, so this public header cannot name it.
+ (id<SentryRRWebEvent>)createBreadcrumbwithTimestamp:(NSDate *)timestamp
                                             category:(NSString *)category
                                              message:(nullable NSString *)message
                                                level:(NSUInteger)level
                                                 data:(nullable NSDictionary<NSString *, id> *)data;

+ (id<SentryRRWebEvent>)createNetworkBreadcrumbWithTimestamp:(NSDate *)timestamp
                                                endTimestamp:(NSDate *)endTimestamp
                                                   operation:(NSString *)operation
                                                 description:(NSString *)description
                                                        data:(NSDictionary<NSString *, id> *)data;

+ (id<SentryReplayBreadcrumbConverter>)createDefaultBreadcrumbConverter;

@end

#endif
NS_ASSUME_NONNULL_END
