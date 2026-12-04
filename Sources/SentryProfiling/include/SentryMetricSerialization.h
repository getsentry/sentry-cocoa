#import "SentryProfilerDefines.h"
#import <Foundation/Foundation.h>

@class SentryMetricReading;

NS_ASSUME_NONNULL_BEGIN

/**
 * @return a dictionary containing all the metric values recorded during the transaction, or @c nil
 * if there were no metrics recorded during the transaction.
 */
FOUNDATION_EXPORT SentrySerializedMetricEntry
    *_Nullable serializeTraceProfileMetricValuesWithNormalizedTime(
        NSArray<SentryMetricReading *> *absoluteTimestampValues, NSString *unit,
        uint64_t startSystemTime, uint64_t endSystemTime);

/**
 * Return a serialized dictionary of the collected metrics.
 * @discussion The dictionary will have the following structure:
 * @code
 * @"<metric-name>": @{
 *      @"unit": @"<unit-name>",
 *      @"values": @[
 *          @{
 *              @"timestamp": @"<NSTimeInterval>",
 *              @"value": @"<numeric-value>"
 *          },
 *          // ... more dictionaries like that ...
 *      ]
 * }
 * @endcode
 */
FOUNDATION_EXPORT NSDictionary<NSString *, id> *serializeContinuousProfileMetrics(
    NSDictionary *state);

NS_ASSUME_NONNULL_END
