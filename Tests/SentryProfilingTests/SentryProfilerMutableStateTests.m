@import SentryProfiling;
#import <XCTest/XCTest.h>

@interface SentryProfilerMutableStateTests : XCTestCase
@end

@implementation SentryProfilerMutableStateTests

- (void)testFrameIndex_whenAddressRepeats_shouldReuseIndexWithoutResolvingSymbolAgain
{
    // -- Arrange --
    SentryProfilerMutableState *state = [[SentryProfilerMutableState alloc] init];
    NSNumber *first = [state frameIndexForInstructionAddress:@"0x1"
                                         resolveFunctionName:^{ return @"firstFunction"; }];
    NSNumber *second = [state frameIndexForInstructionAddress:@"0x2" resolveFunctionName:nil];

    // -- Act --
    NSNumber *repeated =
        [state frameIndexForInstructionAddress:@"0x1"
                           resolveFunctionName:^{
                               XCTFail(@"An indexed frame should not resolve its symbol again");
                               return @"anotherFunction";
                           }];

    // -- Assert --
    XCTAssertEqualObjects(first, @0);
    XCTAssertEqualObjects(second, @1);
    XCTAssertEqualObjects(repeated, first);
    XCTAssertEqualObjects(state.frames, (@[
        @{ @"instruction_addr" : @"0x1", @"function" : @"firstFunction" },
        @{ @"instruction_addr" : @"0x2" },
    ]));
}

- (void)testCopyProfilingData_whenLiveCollectionsGrow_shouldPreserveOriginalCollections
{
    // -- Arrange --
    SentryProfilerMutableState *state = [[SentryProfilerMutableState alloc] init];
    SentryProfilingSample *sample = [[SentryProfilingSample alloc] init];
    [state.samples addObject:sample];
    [state.stacks addObject:@[ @0 ]];
    [state.frames addObject:@{ @"instruction_addr" : @"0x1" }];

    // -- Act --
    NSDictionary *snapshot = [state copyProfilingData];
    [state.samples addObject:[[SentryProfilingSample alloc] init]];
    [state.stacks addObject:@[ @1 ]];
    [state.frames addObject:@{ @"instruction_addr" : @"0x2" }];

    // -- Assert --
    NSDictionary *profile = snapshot[@"profile"];
    XCTAssertEqualObjects(profile[@"samples"], (@[ sample ]));
    XCTAssertEqualObjects(profile[@"stacks"], (@[ @[ @0 ] ]));
    XCTAssertEqualObjects(profile[@"frames"], (@[ @{ @"instruction_addr" : @"0x1" } ]));
}

- (void)testCopyProfilingData_whenThreadMetadataChanges_shouldPreserveOriginalMetadata
{
    // -- Arrange --
    SentryProfilerMutableState *state = [[SentryProfilerMutableState alloc] init];
    state.threadMetadata[@"1"] = [@{ @"name" : @"original", @"priority" : @10 } mutableCopy];

    // -- Act --
    NSDictionary *snapshot = [state copyProfilingData];
    state.threadMetadata[@"1"][@"name"] = @"updated";
    state.threadMetadata[@"2"] = [@{ @"name" : @"new thread" } mutableCopy];

    // -- Assert --
    XCTAssertEqualObjects(snapshot[@"profile"][@"thread_metadata"],
        (@{ @"1" : @ { @"name" : @"original", @"priority" : @10 } }));
}

@end
