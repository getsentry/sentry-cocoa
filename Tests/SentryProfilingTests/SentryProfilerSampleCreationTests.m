@import SentryProfiling;
#import <XCTest/XCTest.h>

@interface SentryProfilerSampleCreationTests : XCTestCase
@end

@implementation SentryProfilerSampleCreationTests

- (void)testSampleCreation_whenStacksRepeat_shouldDeduplicateStacksAndPreserveMetadata
{
    // -- Arrange --
    SentryProfilerMutableState *state = [[SentryProfilerMutableState alloc] init];
    NSArray<NSNumber *> *stack = @[ @1, @2 ];

    // -- Act --
    SentryProfilingSample *first = sentry_profilerSampleWithStack(stack, 42, 12.5, 3, state);
    SentryProfilingSample *second = sentry_profilerSampleWithStack(@[ @1, @2 ], 43, 13.5, 4, state);
    SentryProfilingSample *third = sentry_profilerSampleWithStack(@[ @2 ], 44, 14.5, 5, state);

    // -- Assert --
    XCTAssertEqual(first.absoluteTimestamp, 42U);
    XCTAssertEqual(first.absoluteNSDateInterval, 12.5);
    XCTAssertEqual(first.threadID, 3U);
    XCTAssertEqual(second.absoluteTimestamp, 43U);
    XCTAssertEqual(second.absoluteNSDateInterval, 13.5);
    XCTAssertEqual(second.threadID, 4U);
    XCTAssertEqualObjects(first.stackIndex, @0);
    XCTAssertEqualObjects(second.stackIndex, @0);
    XCTAssertEqualObjects(third.stackIndex, @1);
    XCTAssertEqualObjects(state.stacks, (@[ stack, @[ @2 ] ]));
}

- (void)testSampleCreation_whenStackRepeatsAfterAnotherStack_shouldReuseOriginalIndex
{
    // -- Arrange --
    SentryProfilerMutableState *state = [[SentryProfilerMutableState alloc] init];
    NSArray<NSNumber *> *stackA = @[ @1, @2 ];
    NSArray<NSNumber *> *stackB = @[ @2 ];

    // -- Act --
    SentryProfilingSample *first = sentry_profilerSampleWithStack(stackA, 42, 12.5, 3, state);
    SentryProfilingSample *second = sentry_profilerSampleWithStack(stackB, 43, 13.5, 4, state);
    SentryProfilingSample *third = sentry_profilerSampleWithStack(@[ @1, @2 ], 44, 14.5, 5, state);

    // -- Assert --
    XCTAssertEqualObjects(first.stackIndex, @0);
    XCTAssertEqualObjects(second.stackIndex, @1);
    XCTAssertEqualObjects(third.stackIndex, @0);
    XCTAssertEqualObjects(state.stacks, (@[ stackA, stackB ]));
}

@end
