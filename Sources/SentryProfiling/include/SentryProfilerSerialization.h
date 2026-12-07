#import "SentryProfilerDefines.h"
#import "SentryProfilingFrameMeasurements.h"
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const kSentryProfilerSerializationKeySlowFrameRenders;
FOUNDATION_EXPORT NSString *const kSentryProfilerSerializationKeyFrozenFrameRenders;
FOUNDATION_EXPORT NSString *const kSentryProfilerSerializationKeyFrameRates;

FOUNDATION_EXPORT NSString *sentry_profilerTruncationReasonName(
    SentryProfilerTruncationReason reason);

/** Serialize collected samples and metrics without SDK enrichment or lost-event accounting. */
FOUNDATION_EXPORT NSMutableDictionary<NSString *, id> *_Nullable sentry_serializedTraceProfileData(
    NSDictionary<NSString *, id> *profileData, uint64_t startSystemTime, uint64_t endSystemTime,
    NSString *truncationReason, NSDictionary<NSString *, id> *serializedMetrics,
    NSArray<NSDictionary<NSString *, id> *> *_Nullable debugImages,
    SentryProfilingFrameMeasurements *_Nullable gpuData);

FOUNDATION_EXPORT NSMutableDictionary<NSString *, id> *sentry_serializedContinuousProfileChunk(
    NSDictionary<NSString *, id> *profileData, NSDictionary<NSString *, id> *serializedMetrics,
    NSArray<NSDictionary<NSString *, id> *> *_Nullable debugImages,
    SentryProfilingFrameMeasurements *_Nullable gpuData);

NS_ASSUME_NONNULL_END
