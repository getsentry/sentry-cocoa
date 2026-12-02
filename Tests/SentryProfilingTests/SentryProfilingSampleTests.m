@import SentryProfiling;
#import <XCTest/XCTest.h>

@interface SentryProfilingSampleTests : XCTestCase
@end

@implementation SentryProfilingSampleTests

- (void)testProfilingSample_whenInitialized_shouldPreserveSampleDefaults
{
    // -- Act --
    SentryProfilingSample *sample = [[SentryProfilingSample alloc] init];

    // -- Assert --
    XCTAssertEqual(sample.absoluteTimestamp, 0U);
    XCTAssertEqual(sample.absoluteNSDateInterval, 0);
    XCTAssertEqual(sample.threadID, 0U);
    XCTAssertEqualObjects(sample.stackIndex, @0);
    XCTAssertNil(sample.queueAddress);
}

@end
