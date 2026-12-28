#import "SentryContinuousProfiler.h"

#if SENTRY_TARGET_PROFILING_SUPPORTED

#    import "SentryInternalDefines.h"
#    import "SentryMetricProfiler.h"
#    import "SentryProfiler+Private.h"
#    import "SentryProfilerSDKAdapter.h"
#    import "SentryProfilerState.h"
#    import "SentryProfilingLog.h"
#    include <memory>
#    include <mutex>

#    if SENTRY_HAS_UIKIT
#        import <UIKit/UIKit.h>
#    endif // SENTRY_HAS_UIKIT

#    pragma mark - Private

NSString *const kSentryNotificationContinuousProfileStarted
    = @"io.sentry.notification.continuous-profile-started";

NSTimeInterval kSentryProfilerChunkExpirationInterval = 60;

namespace {
/** @warning: Must be used from a synchronized context. */
std::mutex _threadUnsafe_gContinuousProfilerLock;

/** @warning: Must be used from a synchronized context. */
SentryProfiler *_Nullable _threadUnsafe_gContinuousCurrentProfiler;

id<SentryProfilingCancellation> _Nullable _chunkTimer;

/** @note: The session ID is reused for any profile sessions started in the same app session. */
SentryProfilingId *_profileSessionID;

/**
 * To avoid sending small chunks at the end of profiles, we let the current chunk run to the full
 * time after the call to stop the profiler is received.
 * */
BOOL _stopCalled;

#    if SENTRY_HAS_UIKIT
NSObject *_observerToken;
#    endif // SENTRY_HAS_UIKIT

// Protected by the continuous profiler lock so recording and chunk rotation are atomic.
// A nil buffer selects native frames. An empty buffer means the hybrid SDK saw no delays.
using Frame = NSDictionary<NSString *, NSNumber *>;
struct CustomFrameBuffer {
    NSMutableArray<Frame *> *slow = [[NSMutableArray alloc] init];
    NSMutableArray<Frame *> *frozen = [[NSMutableArray alloc] init];
    NSTimeInterval chunkStart = SentryProfilerSDKAdapter.shared.date.timeIntervalSince1970;

    // Return the next unread index, or count when this category has no room left.
    NSInteger
    appendBatch(BOOL isFrozen, NSInteger index, NSInteger count,
        SentryCustomProfileFrameProvider provider, NSTimeInterval now)
    {
        // A minute at 120 Hz fits even if every frame is delayed. Only materialize
        // accepted measurements, and never ask the producer for frames beyond capacity.
        constexpr NSUInteger maxFrames = 8192;
        auto destination = isFrozen ? frozen : slow;
        // Bound work under the lock even when every input is stale or invalid.
        constexpr NSInteger batchSize = 256;
        const auto end = index + MIN(batchSize, count - index);
        for (; index < end && destination.count < maxFrames; ++index) {
            const auto frame = provider(isFrozen, index);
            if (frame.endTimestamp >= chunkStart && frame.endTimestamp <= now
                && frame.durationNanoseconds > 0) {
                [destination addObject:@{
                    @"timestamp" : @(frame.endTimestamp),
                    @"value" : @(frame.durationNanoseconds)
                }];
            }
        }
        return destination.count == maxFrames ? count : index;
    }

    SentryProfilingFrameMeasurements *
    copyAndClear()
    {
        auto snapshot = [[SentryProfilingFrameMeasurements alloc] initWithSlowFrameTimestamps:slow
                                                                        frozenFrameTimestamps:frozen
                                                                          frameRateTimestamps:@[]];
        clear();
        chunkStart = SentryProfilerSDKAdapter.shared.date.timeIntervalSince1970;
        return snapshot;
    }

    void
    clear()
    {
        [slow removeAllObjects];
        [frozen removeAllObjects];
    }
};
std::unique_ptr<CustomFrameBuffer> _customFrames;

void
disableTimer()
{
    [_chunkTimer cancel];
    _chunkTimer = nil;
}

void
_sentry_threadUnsafe_transmitChunkEnvelope(void)
{
    if (_threadUnsafe_gContinuousCurrentProfiler == nil) {
        SENTRY_PROFILING_LOG_DEBUG(
            @"No continuous profiler is currently running, so no chunk can be transmitted.");
        return;
    }
    SentryProfiler *_Nonnull profiler
        = SENTRY_UNWRAP_NULLABLE(SentryProfiler, _threadUnsafe_gContinuousCurrentProfiler);
    const auto profilerState = [profiler.state copyAndClearProfilingData];

    NSDictionary *_Nonnull metricProfilerState =
        [profiler.metricProfiler copyAndClearMetricProfilerData];

    SentryProfilingFrameMeasurements *screenFrameData = nil;
    if (_customFrames) {
        screenFrameData = _customFrames->copyAndClear();
    }
#    if SENTRY_HAS_UIKIT
    if (!_customFrames) {
        screenFrameData = [SentryProfilerSDKAdapter.shared copyFrameMeasurements];
    }
    [SentryProfilerSDKAdapter.shared resetProfilingTimestamps];
#    endif // SENTRY_HAS_UIKIT

    // Capture profiler ID on main thread since we need it for the background work
    const auto profilerID = profiler.profilerId;
    [SentryProfilerSDKAdapter.shared
        captureProfileChunkWithID:profilerID
                             data:profilerState
                          metrics:^{
                              return serializeContinuousProfileMetrics(metricProfilerState);
                          }
                           frames:screenFrameData];
}

void
_sentry_unsafe_stopTimerAndCleanup()
{
    disableTimer();
    if (_customFrames) {
        _customFrames->clear();
    }
#    if SENTRY_HAS_UIKIT
    if (_observerToken != nil) {
        [SentryProfilerSDKAdapter.shared removeObserver:_observerToken];
        _observerToken = nil;
    }
#    endif // SENTRY_HAS_UIKIT

    [_threadUnsafe_gContinuousCurrentProfiler stopForReason:SentryProfilerTruncationReasonNormal];
    _threadUnsafe_gContinuousCurrentProfiler = nil;
}
} // namespace

@implementation SentryContinuousProfiler

#    pragma mark - Public

+ (void)start
{
    SentryProfiler *profiler;
    {
        std::lock_guard<std::mutex> l(_threadUnsafe_gContinuousProfilerLock);

        _stopCalled = NO;

        if ([_threadUnsafe_gContinuousCurrentProfiler isRunning]) {
            SENTRY_PROFILING_LOG_DEBUG(@"A continuous profiler is already running.");
            return;
        }

        if (!(_threadUnsafe_gContinuousCurrentProfiler =
                    [[SentryProfiler alloc] initWithMode:SentryProfilerModeContinuous])) {
            SENTRY_PROFILING_LOG_WARN(@"Continuous profiler was unable to be initialized.");
            return;
        }

        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{ _profileSessionID = [[SentryProfilingId alloc] init]; });
        _threadUnsafe_gContinuousCurrentProfiler.profilerId = _profileSessionID;
        profiler = _threadUnsafe_gContinuousCurrentProfiler;
        if (_customFrames) {
            _customFrames->chunkStart = SentryProfilerSDKAdapter.shared.date.timeIntervalSince1970;
        }
#    if SENTRY_HAS_UIKIT
        _observerToken = [SentryProfilerSDKAdapter.shared
            addObserverForName:UIApplicationWillResignActiveNotification
                         block:^{
                             std::lock_guard<std::mutex> observerLock(
                                 _threadUnsafe_gContinuousProfilerLock);
                             if (_threadUnsafe_gContinuousCurrentProfiler == profiler) {
                                 _sentry_unsafe_stopTimerAndCleanup();
                             }
                         }];
#    endif // SENTRY_HAS_UIKIT
    }
    [SentryProfilerSDKAdapter.shared
        postNotification:[[NSNotification alloc]
                             initWithName:kSentryNotificationContinuousProfileStarted
                                   object:nil
                                 userInfo:nil]];
    [self scheduleTimerForProfiler:profiler];
}

+ (BOOL)isCurrentlyProfiling
{
    std::lock_guard<std::mutex> l(_threadUnsafe_gContinuousProfilerLock);
    return [_threadUnsafe_gContinuousCurrentProfiler isRunning];
}

+ (void)stop
{
    std::lock_guard<std::mutex> l(_threadUnsafe_gContinuousProfilerLock);

    if (![_threadUnsafe_gContinuousCurrentProfiler isRunning]) {
        SENTRY_PROFILING_LOG_DEBUG(@"No continuous profiler is currently running.");
        return;
    }

#    if defined(DEBUG) || defined(SENTRY_UI_TEST_SUPPORT) // Test support.
    // we want to allow immediately stopping a continuous profile for a UI test, since those
    // currently only test launch profiles, and there is no reliable way to make the UI test
    // wait until the continuous profile chunk would finish (behavior introduced in
    // https://github.com/getsentry/sentry-cocoa/pull/4214). we just want to look in its samples
    // for a call to main()
    if ([NSProcessInfo.processInfo.arguments
            containsObject:@"--io.sentry.profiling.continuous-profiler-immediate-stop"]) {
        _sentry_threadUnsafe_transmitChunkEnvelope();
        _sentry_unsafe_stopTimerAndCleanup();
        return;
    }
#    endif // defined(DEBUG) || defined(SENTRY_UI_TEST_SUPPORT)

    SENTRY_PROFILING_LOG_DEBUG(@"Stopping continuous profiler after current chunk completes.");
    _stopCalled = YES;
}

+ (nullable SentryProfilingId *)currentProfilerID
{
    std::lock_guard<std::mutex> l(_threadUnsafe_gContinuousProfilerLock);
    return _threadUnsafe_gContinuousCurrentProfiler.profilerId;
}

+ (BOOL)useCustomFrameMeasurements
{
    std::lock_guard<std::mutex> l(_threadUnsafe_gContinuousProfilerLock);
    return _customFrames != nullptr;
}

+ (void)setUseCustomFrameMeasurements:(BOOL)enabled
{
    std::lock_guard<std::mutex> l(_threadUnsafe_gContinuousProfilerLock);
    if (enabled && !_customFrames) {
        _customFrames = std::make_unique<CustomFrameBuffer>();
    } else if (!enabled) {
        _customFrames.reset();
    }
}

+ (void)recordFrameMeasurementsWithSlowCount:(NSInteger)slowCount
                                 frozenCount:(NSInteger)frozenCount
                                    provider:(NS_NOESCAPE SentryCustomProfileFrameProvider)provider
{
    NSInteger slowIndex = 0;
    NSInteger frozenIndex = 0;
    while (slowIndex < slowCount || frozenIndex < frozenCount) {
        std::lock_guard<std::mutex> l(_threadUnsafe_gContinuousProfilerLock);
        if (!_customFrames || ![_threadUnsafe_gContinuousCurrentProfiler isRunning]) {
            return;
        }
        const auto now = SentryProfilerSDKAdapter.shared.date.timeIntervalSince1970;
        slowIndex = _customFrames->appendBatch(NO, slowIndex, slowCount, provider, now);
        frozenIndex = _customFrames->appendBatch(YES, frozenIndex, frozenCount, provider, now);
    }
}

#    pragma mark - Private

/**
 * Schedule a timeout timer on the main thread.
 * @warning from NSTimer.h: Timers scheduled in an async context may never fire.
 */
+ (void)scheduleTimerForProfiler:(SentryProfiler *)profiler
{
    [SentryProfilerSDKAdapter.shared dispatchAsyncOnMainIfNotMainThread:^{
        std::lock_guard<std::mutex> l(_threadUnsafe_gContinuousProfilerLock);
        if (_threadUnsafe_gContinuousCurrentProfiler != profiler || !profiler.isRunning) {
            return;
        }
        if (_chunkTimer != nil) {
            SENTRY_PROFILING_LOG_WARN(
                @"There was already a timer in flight, but this codepath shouldn't be "
                @"taken if there is no profiler running.");
            return;
        }

        _chunkTimer = [SentryProfilerSDKAdapter.shared
            scheduleTimerWithInterval:kSentryProfilerChunkExpirationInterval
                              repeats:YES
                                block:^{ [self timerExpiredForProfiler:profiler]; }];
    }];
}

+ (void)timerExpiredForProfiler:(SentryProfiler *)profiler
{
    {
        std::lock_guard<std::mutex> l(_threadUnsafe_gContinuousProfilerLock);
        if (_threadUnsafe_gContinuousCurrentProfiler != profiler) {
            return;
        }
        if (![_threadUnsafe_gContinuousCurrentProfiler isRunning]) {
            SENTRY_PROFILING_LOG_WARN(
                @"Current profiler is not running. Sending whatever data it has left "
                @"and disabling the timer from running again.");
            disableTimer();
        }

        _sentry_threadUnsafe_transmitChunkEnvelope();

        if (!_stopCalled) {
            return;
        }
    }

    SENTRY_PROFILING_LOG_DEBUG(
        @"Last continuous profile chunk transmitted after stop called, shutting down profiler.");

    std::lock_guard<std::mutex> l(_threadUnsafe_gContinuousProfilerLock);
    if (_threadUnsafe_gContinuousCurrentProfiler == profiler && _stopCalled) {
        _sentry_unsafe_stopTimerAndCleanup();
    }
}

+ (void)stopTimerAndCleanup
{
    std::lock_guard<std::mutex> l(_threadUnsafe_gContinuousProfilerLock);
    _sentry_unsafe_stopTimerAndCleanup();
}

#    pragma mark - Testing

#    if defined(DEBUG) // Test support.
+ (nullable SentryProfiler *)profiler
{
    std::lock_guard<std::mutex> l(_threadUnsafe_gContinuousProfilerLock);
    return _threadUnsafe_gContinuousCurrentProfiler;
}

+ (void)transmitChunkEnvelope
{
    std::lock_guard<std::mutex> l(_threadUnsafe_gContinuousProfilerLock);
    _sentry_threadUnsafe_transmitChunkEnvelope();
}
#    endif // defined(DEBUG)

@end

#endif // SENTRY_TARGET_PROFILING_SUPPORTED
