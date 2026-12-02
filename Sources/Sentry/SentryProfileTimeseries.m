#import "SentryProfileTimeseries.h"
#import "SentryInternalDefines.h"

#if SENTRY_TARGET_PROFILING_SUPPORTED

#    import "SentryInternalDefines.h"
#    import "SentryProfilingLog.h"
#    if SENTRY_HAS_UIKIT
#        import "SentryFormatter.h"
#        import "SentryTime.h"
#    endif // SENTRY_HAS_UIKIT

#    if SENTRY_HAS_UIKIT
NSArray<SentrySerializedMetricEntry *> *
sentry_sliceTraceProfileGPUData(SentryFrameInfoTimeSeries *frameInfo, uint64_t startSystemTime,
    uint64_t endSystemTime, BOOL useMostRecentRecording)
{
    NSMutableArray<SentrySerializedMetricEntry *> *slicedGPUEntries =
        [NSMutableArray<SentrySerializedMetricEntry *> array];
    __block NSNumber *_Nullable nearestPredecessorValue;
    [frameInfo enumerateObjectsUsingBlock:^(
        NSDictionary<NSString *, NSNumber *> *_Nonnull obj, NSUInteger idx, BOOL *_Nonnull stop) {
        unsigned long long timestamp = obj[@"timestamp"].unsignedLongLongValue;

        if (!orderedChronologically(startSystemTime, timestamp)) {
            SENTRY_PROFILING_LOG_DEBUG(@"GPU info recorded (%llu) before transaction start (%llu), "
                                       @"will not report it.",
                timestamp, startSystemTime);
            nearestPredecessorValue = obj[@"value"];
            return;
        }

        if (!orderedChronologically(timestamp, endSystemTime)) {
            SENTRY_PROFILING_LOG_DEBUG(
                @"GPU info recorded after transaction finished, won't record.");
            return;
        }
        uint64_t relativeTimestamp = getDurationNs(startSystemTime, timestamp);

        NSMutableDictionary *entry =
            [@ { @"elapsed_since_start_ns" : sentry_stringForUInt64(relativeTimestamp) }
                mutableCopy];
        NSNumber *value = obj[@"value"];
        if (value != nil && ![value isKindOfClass:[NSNull class]]) {
            entry[@"value"] = value;
        }
        [slicedGPUEntries addObject:entry];
    }];
    if (useMostRecentRecording && slicedGPUEntries.count == 0 && nearestPredecessorValue != nil
        && ![nearestPredecessorValue isKindOfClass:[NSNull class]]) {
        [slicedGPUEntries addObject:@ {
            @"elapsed_since_start_ns" : @"0",
            @"value" : SENTRY_UNWRAP_NULLABLE(NSNumber, nearestPredecessorValue),
        }];
    }
    return slicedGPUEntries;
}
#    endif // SENTRY_HAS_UIKIT

#endif // SENTRY_TARGET_PROFILING_SUPPORTED
