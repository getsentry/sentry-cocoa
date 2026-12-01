#import "SentryProfileTimeseries.h"

#import "SentryFormatter.h"
#import "SentryProfilingLog.h"
#import "SentryTime.h"

NSArray<NSDictionary<NSString *, id> *> *
sentry_sliceTraceProfileGPUData(SentryFrameInfoTimeSeries *frameInfo, uint64_t startSystemTime,
    uint64_t endSystemTime, BOOL useMostRecentRecording)
{
    NSMutableArray<NSDictionary<NSString *, id> *> *slicedGPUEntries =
        [NSMutableArray<NSDictionary<NSString *, id> *> array];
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
            @"value" : (NSNumber *_Nonnull)nearestPredecessorValue,
        }];
    }
    return slicedGPUEntries;
}
