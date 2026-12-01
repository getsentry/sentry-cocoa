#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSUInteger, SentryProfilerMode) {
    SentryProfilerModeTrace,
    SentryProfilerModeContinuous,
};

typedef NS_ENUM(NSUInteger, SentryProfilerTruncationReason) {
    SentryProfilerTruncationReasonNormal,
    SentryProfilerTruncationReasonTimeout,
    SentryProfilerTruncationReasonAppMovedToBackground,
};

FOUNDATION_EXPORT NSTimeInterval kSentryProfilerChunkExpirationInterval;
FOUNDATION_EXPORT NSTimeInterval kSentryProfilerTimeoutInterval;

FOUNDATION_EXPORT NSString *const kSentryMetricProfilerSerializationKeyMemoryFootprint;
FOUNDATION_EXPORT NSString *const kSentryMetricProfilerSerializationKeyCPUUsage;
FOUNDATION_EXPORT NSString *const kSentryMetricProfilerSerializationKeyCPUEnergyUsage;

FOUNDATION_EXPORT NSString *const kSentryMetricProfilerSerializationUnitBytes;
FOUNDATION_EXPORT NSString *const kSentryMetricProfilerSerializationUnitPercentage;
FOUNDATION_EXPORT NSString *const kSentryMetricProfilerSerializationUnitNanoJoules;

// The next two types are technically the same as far as the type system is concerned, but they
// actually contain different mixes of value types, so define them separately. If they ever change,
// the usage sites already specify which type each should be.

/**
 * A structure to hold a single metric reading and the time it was taken, as a dictionary with keyed
 * values either of type @c NSNumber for the reading value, or @c NSString for the timestamp (we
 * just encode @c uint64_t as a string since JSON doesn't officially support it).
 * @note: For continuous profiling, this will only contain @c NSNumber values because we will store
 * timestamps as seconds since the Unix epoch, so we don't have to send them to the backend as @c
 * NSString .
 */
typedef NSDictionary<NSString *, id /* <NSNumber, NSString> */> SentrySerializedMetricReading;

/**
 * A structure containing the timeseries of values for a particular metric type, as a dictionary
 * with keyed values either of type @c NSString, for unit names, or an array of metrics entries
 * containing the values and timestamps in the above typedef. Frame slicing also uses this type
 * for individual serialized frame readings.
 */
typedef NSDictionary<NSString *, id> SentrySerializedMetricEntry;

NS_ASSUME_NONNULL_END
