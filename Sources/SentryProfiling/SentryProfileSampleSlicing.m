#import "SentryProfileSampleSlicing.h"
#import "SentryProfilingLog.h"

/**
 * Print a debug log to help diagnose slicing errors.
 * @param start @c YES if this is an attempt to find the start of the sliced data based on the
 * transaction start; @c NO if it's trying to find the end of the sliced data based on the
 * transaction's end, to accurately describe what's happening in the log statement.
 */
static void
_sentry_logSlicingFailureWithArray(NSArray<SentryProfilingSample *> *array,
    uint64_t startSystemTime, uint64_t endSystemTime, BOOL start)
{
    if (array.count == 0) {
        SENTRY_PROFILING_LOG_WARN(@"Should not have attempted to slice an empty array.");
        NSCAssert(NO, @"Should not have attempted to slice an empty array.");
        return;
    }

    if (![SentryProfilingLog.logger shouldLog:SentryProfilingLogLevelDebug]) {
        return;
    }

    uint64_t firstSampleAbsoluteTime = array.firstObject.absoluteTimestamp;
    uint64_t lastSampleAbsoluteTime = array.lastObject.absoluteTimestamp;
    uint64_t firstSampleRelativeToTransactionStart = firstSampleAbsoluteTime - startSystemTime;
    uint64_t lastSampleRelativeToTransactionStart = lastSampleAbsoluteTime - startSystemTime;
    SENTRY_PROFILING_LOG_DEBUG(
        @"[slice %@] Could not find any%@ sample taken during the transaction "
        @"(first sample taken at: %llu; last: %llu; transaction start: %llu; end: "
        @"%llu; first sample relative to transaction start: %lld; last: %lld).",
        start ? @"start" : @"end", start ? @"" : @" other", firstSampleAbsoluteTime,
        lastSampleAbsoluteTime, startSystemTime, endSystemTime,
        firstSampleRelativeToTransactionStart, lastSampleRelativeToTransactionStart);
}

NSArray<SentryProfilingSample *> *_Nullable sentry_slicedProfileSamples(
    NSArray<SentryProfilingSample *> *samples, uint64_t startSystemTime, uint64_t endSystemTime)
{
    if (samples.count == 0) {
        return nil;
    }

    SENTRY_PROFILING_LOG_DEBUG(
        @"Finding relevant samples from %lu total.", (unsigned long)samples.count);

    NSUInteger firstIndex = [samples indexOfObjectPassingTest:^BOOL(
        SentryProfilingSample *_Nonnull sample, NSUInteger idx, BOOL *_Nonnull stop) {
        *stop = sample.absoluteTimestamp >= startSystemTime;
        return *stop;
    }];

    if (firstIndex == NSNotFound) {
        _sentry_logSlicingFailureWithArray(samples, startSystemTime, endSystemTime, /*start*/ YES);
        return nil;
    } else {
        SENTRY_PROFILING_LOG_DEBUG(
            @"Found first slice sample at index %lu", (unsigned long)firstIndex);
    }

    NSUInteger lastIndex =
        [samples indexOfObjectWithOptions:NSEnumerationReverse
                              passingTest:^BOOL(SentryProfilingSample *_Nonnull sample,
                                  NSUInteger idx, BOOL *_Nonnull stop) {
                                  *stop = sample.absoluteTimestamp <= endSystemTime;
                                  return *stop;
                              }];

    if (lastIndex == NSNotFound) {
        _sentry_logSlicingFailureWithArray(samples, startSystemTime, endSystemTime, /*start*/ NO);
        return nil;
    } else {
        SENTRY_PROFILING_LOG_DEBUG(
            @"Found last slice sample at index %lu", (unsigned long)lastIndex);
    }

    NSRange range = NSMakeRange(firstIndex, (lastIndex - firstIndex) + 1);
    NSIndexSet *indices = [NSIndexSet indexSetWithIndexesInRange:range];
    return [samples objectsAtIndexes:indices];
}
