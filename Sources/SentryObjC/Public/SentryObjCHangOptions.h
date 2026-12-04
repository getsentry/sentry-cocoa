#import <Foundation/Foundation.h>
#if !__has_include(<SentryObjC/SentryObjCDefines.h>)
#    import "SentryObjCDefines.h"
#    import "SentryObjCDuration.h"
#    import "SentryObjCEvent.h"
#    import "SentryObjCHint.h"
#else
#    import <SentryObjC/SentryObjCDefines.h>
#    import <SentryObjC/SentryObjCDuration.h>
#    import <SentryObjC/SentryObjCEvent.h>
#    import <SentryObjC/SentryObjCHint.h>
#endif

NS_ASSUME_NONNULL_BEGIN

/// Experimental options for run-loop-based App Hangs V3 tracking.
/// Configure before starting the SDK. Timings are independent of the legacy appHangTimeoutInterval.
@interface SentryObjCHangOptions : NSObject

#if !SDK_V10
/// Selects V3 exclusively instead of V1/V2, regardless of enableAppHangTracking. Defaults to NO.
/// In v10, V3 is always enabled and this option is removed. Use beforeSendHang to drop reports.
@property (nonatomic) BOOL enableV3;
#endif // !SDK_V10

/// The delay before all-thread sampling begins. Defaults to 250 milliseconds.
/// Non-positive values are normalized to zero, starting sampling as soon as a delay is detected.
@property (nonatomic, strong) SentryObjCDuration *profilingThreshold;

/// The interval between all-thread snapshots. Defaults to 50 milliseconds.
/// Non-positive values emit a warning and restore the default.
@property (nonatomic, strong) SentryObjCDuration *profilingSampleInterval;

/// The minimum hang duration eligible for reporting. Defaults to 1 second.
/// Diagnostics are discarded when a delay recovers below this threshold.
/// Non-positive values are normalized to zero, making every detected hang eligible for reporting.
@property (nonatomic, strong) SentryObjCDuration *reportingThreshold;

/// The maximum sampling duration, measured from sampling start. Defaults to 10 seconds.
/// Hang outcome tracking continues after sampling stops.
/// Non-positive values emit a warning and restore the default. Profiling cannot be disabled.
@property (nonatomic, strong) SentryObjCDuration *profilingMaxDuration;

/// Filters fatal and non-fatal V3 hang reports before global event filtering.
/// The hint provides access to report attachments. Return an event to continue through global
/// beforeSend filtering, or nil to drop it without disabling detection or outcome tracking.
/// Defaults to nil, retaining reports for global filtering.
@property (nonatomic, copy, nullable) SentryObjCEvent *_Nullable (^beforeSendHang)
    (SentryObjCEvent *event, SentryObjCHint *hint);

/// Creates hang tracking options with default values.
- (instancetype)init;

@end

NS_ASSUME_NONNULL_END
