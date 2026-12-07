@import SentryProfiling;
#import <XCTest/XCTest.h>

@interface SentryProfileSampleSlicingTests : XCTestCase
@end

@implementation SentryProfileSampleSlicingTests

- (void)testSliceProfileSamples_whenSamplesMeetBounds_shouldIncludeBothEndpoints
{
    // -- Arrange --
    NSMutableArray<SentryProfilingSample *> *samples = [NSMutableArray array];
    for (NSNumber *timestamp in @[ @99, @100, @150, @200, @201 ]) {
        SentryProfilingSample *sample = [[SentryProfilingSample alloc] init];
        sample.absoluteTimestamp = timestamp.unsignedLongLongValue;
        [samples addObject:sample];
    }

    // -- Act --
    NSArray<SentryProfilingSample *> *slice = sentry_slicedProfileSamples(samples, 100, 200);

    // -- Assert --
    XCTAssertEqualObjects(slice, (@[ samples[1], samples[2], samples[3] ]));
}

- (void)testSliceProfileSamples_whenInputIsEmpty_shouldReturnNil
{
    // -- Act --
    NSArray<SentryProfilingSample *> *slice = sentry_slicedProfileSamples(@[], 100, 200);

    // -- Assert --
    XCTAssertNil(slice);
}

@end
