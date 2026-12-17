#import <Foundation/Foundation.h>
#if !__has_include(<SentryObjC/SentryObjCDefines.h>)
#    import "SentryObjCDefines.h"
#else
#    import <SentryObjC/SentryObjCDefines.h>
#endif

NS_ASSUME_NONNULL_BEGIN

/// A configuration-focused polyfill for Swift Duration, retaining attosecond precision.
/// Invalid or overflowing factory inputs are logged and return zero instead of trapping.
@interface SentryObjCDuration : NSObject
SENTRY_NO_INIT

/// Creates a duration by adding attoseconds to seconds, normalizing signed components.
- (instancetype)initWithSecondsComponent:(int64_t)secondsComponent
                    attosecondsComponent:(int64_t)attosecondsComponent;

/// The normalized signed seconds component. Logs and returns zero if it cannot fit in int64_t.
@property (nonatomic, readonly) int64_t secondsComponent;

/// The normalized signed subsecond attoseconds component, with magnitude below one second.
@property (nonatomic, readonly) int64_t attosecondsComponent;

/// A floating-point conversion to seconds. This conversion can round.
@property (nonatomic, readonly) NSTimeInterval timeInterval;

/// Creates a duration from seconds, rounded to the nearest attosecond.
+ (instancetype)seconds:(NSTimeInterval)value;

/// Creates a duration from milliseconds, rounded to the nearest attosecond.
+ (instancetype)milliseconds:(double)value;

@end

NS_ASSUME_NONNULL_END
