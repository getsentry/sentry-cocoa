#import "SentryProfilerState+Backtrace.h"
#import <XCTest/XCTest.h>

@interface SentryProfilerStateTests : XCTestCase
@end

@implementation SentryProfilerStateTests

- (void)testCopyAndClear_whenBacktracesWereAppended_shouldReturnCollectedProfile
{
    // -- Arrange --
    SentryProfilerState *state = [[SentryProfilerState alloc] init];
    const sentry::profiling::Backtrace backtrace = { { 1, "worker", 10 }, 42, { 0x10 } };
    [state appendBacktrace:backtrace
              dateProvider:[]() -> NSTimeInterval { return 12.5; }
               symbolicate:NO
                  debugLog:nullptr];

    // -- Act --
    NSDictionary *data = [state copyAndClearProfilingData][@"profile"];

    // -- Assert --
    NSArray<SentryProfilingSample *> *samples = data[@"samples"];
    XCTAssertEqual(samples.count, 1U);
    XCTAssertEqual(samples.firstObject.absoluteTimestamp, 42U);
    XCTAssertEqual(samples.firstObject.absoluteNSDateInterval, 12.5);
    XCTAssertEqual(samples.firstObject.threadID, 1U);
    XCTAssertEqualObjects(samples.firstObject.stackIndex, @0);
    XCTAssertEqualObjects(data[@"stacks"], (@[ @[ @0 ] ]));
    XCTAssertEqualObjects(
        data[@"thread_metadata"], (@{ @"1" : @ { @"name" : @"worker", @"priority" : @10 } }));
    XCTAssertEqualObjects([state copyProfilingData][@"profile"][@"samples"], @[]);
}

@end
