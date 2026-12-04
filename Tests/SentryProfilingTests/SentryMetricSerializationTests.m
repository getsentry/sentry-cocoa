@import SentryProfiling;
#import <XCTest/XCTest.h>

@interface SentryMetricSerializationTests : XCTestCase
@end

static SentryMetricReading *
metricReading(NSNumber *value, uint64_t systemTime, NSTimeInterval dateInterval)
{
    SentryMetricReading *reading = [[SentryMetricReading alloc] init];
    reading.value = value;
    reading.absoluteSystemTimestamp = systemTime;
    reading.absoluteNSDateInterval = dateInterval;
    return reading;
}

@implementation SentryMetricSerializationTests

- (void)testSerializeTraceMetrics_whenReadingsSpanWindow_shouldIncludeBoundaries
{
    // -- Arrange --
    NSArray<SentryMetricReading *> *readings = @[
        metricReading(@1, 99, 1),
        metricReading(@2, 100, 2),
        metricReading(@3, 200, 3),
        metricReading(@4, 201, 4),
    ];

    // -- Act --
    SentrySerializedMetricEntry *serialized = serializeTraceProfileMetricValuesWithNormalizedTime(
        readings, kSentryMetricProfilerSerializationUnitBytes, 100, 200);

    // -- Assert --
    XCTAssertEqualObjects(serialized, (@{
        @"unit" : @"byte",
        @"values" : @[
            @{ @"elapsed_since_start_ns" : @"0", @"value" : @2 },
            @{ @"elapsed_since_start_ns" : @"100", @"value" : @3 },
        ],
    }));
}

- (void)testSerializeTraceMetrics_whenNoReadingIsInWindow_shouldReturnNil
{
    // -- Arrange --
    NSArray<SentryMetricReading *> *readings = @[ metricReading(@1, 99, 1) ];

    // -- Act & Assert --
    XCTAssertNil(serializeTraceProfileMetricValuesWithNormalizedTime(
        readings, kSentryMetricProfilerSerializationUnitBytes, 100, 200));
}

- (void)testSerializeContinuousMetrics_whenReadingsExist_shouldUseAbsoluteNumericTimestamps
{
    // -- Arrange --
    NSDictionary *state = @{
        kSentryMetricProfilerSerializationKeyCPUUsage : @[ metricReading(@10, 100, 12.5) ],
        kSentryMetricProfilerSerializationKeyCPUEnergyUsage : @[ metricReading(@250, 200, 12.75) ],
        kSentryMetricProfilerSerializationKeyMemoryFootprint : @[ metricReading(@4096, 300, 13) ],
    };

    // -- Act --
    NSDictionary *serialized = serializeContinuousProfileMetrics(state);

    // -- Assert --
    XCTAssertEqualObjects(serialized, (@{
        @"cpu_usage" :
            @ { @"unit" : @"percent", @"values" : @[ @{ @"timestamp" : @12.5, @"value" : @10 } ] },
        @"cpu_energy_usage" : @ {
            @"unit" : @"nanojoule",
            @"values" : @[ @{ @"timestamp" : @12.75, @"value" : @250 } ]
        },
        @"memory_footprint" :
            @ { @"unit" : @"byte", @"values" : @[ @{ @"timestamp" : @13, @"value" : @4096 } ] },
    }));
}

- (void)testSerializeContinuousMetrics_whenReadingsAreEmptyOrMissing_shouldOmitMetrics
{
    // -- Arrange --
    NSDictionary *state = @{ kSentryMetricProfilerSerializationKeyCPUUsage : @[] };

    // -- Act & Assert --
    XCTAssertEqualObjects(serializeContinuousProfileMetrics(state), (@{ }));
}

@end
