@import SentryProfiling;
#import <XCTest/XCTest.h>

@interface SentryProfilerSerializationTests : XCTestCase
@end

@implementation SentryProfilerSerializationTests

- (void)testProfilerSerializationHeader_whenImported_shouldExposeFrameKeys
{
    // -- Act & Assert --
    XCTAssertEqualObjects(kSentryProfilerSerializationKeySlowFrameRenders, @"slow_frame_renders");
    XCTAssertEqualObjects(
        kSentryProfilerSerializationKeyFrozenFrameRenders, @"frozen_frame_renders");
    XCTAssertEqualObjects(kSentryProfilerSerializationKeyFrameRates, @"screen_frame_rates");
}

- (void)testTraceSerialization_whenSamplesAreValid_shouldReturnOnlyProfilingFields
{
    // -- Arrange --
    SentryProfilingSample *first = [[SentryProfilingSample alloc] init];
    first.absoluteTimestamp = 100;
    first.threadID = 1;
    SentryProfilingSample *last = [[SentryProfilingSample alloc] init];
    last.absoluteTimestamp = 200;
    last.threadID = 1;
    NSDictionary *profileData = @{ @"profile" : @ { @"samples" : @[ first, last ] } };
    NSDictionary *metrics = @{ @"cpu_usage" : @ { @"unit" : @"percent", @"values" : @[] } };
    NSArray *images = @[ @{ @"type" : @"macho" } ];

    // -- Act --
    NSDictionary *payload
        = sentry_serializedTraceProfileData(profileData, 100, 200, @"normal", metrics, images, nil);

    // -- Assert --
    XCTAssertEqualObjects([NSSet setWithArray:payload.allKeys], ([NSSet setWithArray:@[
        @"profile", @"version", @"truncation_reason", @"measurements", @"debug_meta"
    ]]));
    XCTAssertEqualObjects(payload[@"version"], @"1");
    XCTAssertEqualObjects(payload[@"truncation_reason"], @"normal");
    XCTAssertEqualObjects(payload[@"measurements"], metrics);
    XCTAssertEqualObjects(payload[@"debug_meta"], (@{ @"images" : images }));
    NSArray *samples = payload[@"profile"][@"samples"];
    XCTAssertEqual(samples.count, 2U);
    XCTAssertEqualObjects(samples.firstObject[@"elapsed_since_start_ns"], @"0");
    XCTAssertEqualObjects(samples.lastObject[@"thread_id"], @"1");
}

- (void)testContinuousSerialization_whenChunkHasZeroOrOneSample_shouldReturnOnlyProfilingFields
{
    for (NSUInteger sampleCount = 0; sampleCount <= 1; sampleCount++) {
        // -- Arrange --
        NSMutableArray *samples = [NSMutableArray array];
        if (sampleCount == 1) {
            SentryProfilingSample *sample = [[SentryProfilingSample alloc] init];
            sample.absoluteNSDateInterval = 12.5;
            sample.threadID = 2;
            [samples addObject:sample];
        }
        NSDictionary *profileData = @{ @"profile" : @ { @"samples" : samples } };

        // -- Act --
        NSDictionary *payload
            = sentry_serializedContinuousProfileChunk(profileData, @{ }, @[], nil);

        // -- Assert --
        XCTAssertEqualObjects([NSSet setWithArray:payload.allKeys],
            ([NSSet setWithArray:@[ @"profile", @"version" ]]));
        XCTAssertEqualObjects(payload[@"version"], @"2");
        NSArray *serializedSamples = payload[@"profile"][@"samples"];
        XCTAssertEqual(serializedSamples.count, sampleCount);
        if (sampleCount == 1) {
            XCTAssertEqualObjects(serializedSamples.firstObject[@"timestamp"], @12.5);
            XCTAssertEqualObjects(serializedSamples.firstObject[@"thread_id"], @"2");
        }
    }
}

- (void)testProfileSerialization_whenFrameMeasurementsAreProvided_shouldIncludeMeasurements
{
    // -- Arrange --
    SentryProfilingSample *first = [[SentryProfilingSample alloc] init];
    first.absoluteTimestamp = 100;
    SentryProfilingSample *last = [[SentryProfilingSample alloc] init];
    last.absoluteTimestamp = 200;
    NSDictionary *profileData = @{ @"profile" : @ { @"samples" : @[ first, last ] } };
    SentryProfilingFrameMeasurements *frames =
        [[SentryProfilingFrameMeasurements alloc] initWithSlowFrameTimestamps:@[
            @{ @"timestamp" : @150, @"value" : @20 },
        ]
                                                        frozenFrameTimestamps:@[]
                                                          frameRateTimestamps:@[]];
    SentryProfilingFrameMeasurements *continuousFrames =
        [[SentryProfilingFrameMeasurements alloc] initWithSlowFrameTimestamps:@[
            @{ @"timestamp" : @12.5, @"value" : @20 },
        ]
                                                        frozenFrameTimestamps:@[]
                                                          frameRateTimestamps:@[]];

    // -- Act --
    NSDictionary *trace
        = sentry_serializedTraceProfileData(profileData, 100, 200, @"normal", @{ }, nil, frames);
    NSDictionary *continuous
        = sentry_serializedContinuousProfileChunk(profileData, @{ }, nil, continuousFrames);

    // -- Assert --
    XCTAssertEqualObjects(trace[@"measurements"], (@{
        @"slow_frame_renders" : @ {
            @"unit" : @"nanosecond",
            @"values" : @[ @{ @"elapsed_since_start_ns" : @"50", @"value" : @20 } ],
        },
    }));
    XCTAssertEqualObjects(continuous[@"measurements"], (@{
        @"slow_frame_renders" : @ {
            @"unit" : @"nanosecond",
            @"values" : @[ @{ @"timestamp" : @12.5, @"value" : @20 } ],
        },
    }));
}

@end
