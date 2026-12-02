@import SentryProfiling;
#import <XCTest/XCTest.h>

@interface SentryProfilingFrameMeasurementsTests : XCTestCase
@end

@implementation SentryProfilingFrameMeasurementsTests

- (void)testFrameMeasurements_whenSourceChanges_shouldKeepSnapshot
{
    // -- Arrange --
    NSMutableArray *slowFrames =
        [NSMutableArray arrayWithObject:@{ @"timestamp" : @10, @"value" : @20 }];
    SentryProfilingFrameMeasurements *snapshot =
        [[SentryProfilingFrameMeasurements alloc] initWithSlowFrameTimestamps:slowFrames
                                                        frozenFrameTimestamps:@[]
                                                          frameRateTimestamps:@[]];

    // -- Act --
    [slowFrames removeAllObjects];

    // -- Assert --
    XCTAssertEqualObjects(
        snapshot.slowFrameTimestamps, (@[ @{ @"timestamp" : @10, @"value" : @20 } ]));
}

@end
