@import SentryObjC;
@import XCTest;

@interface SentryObjCInternalStacktraceApiIntegrationTests : XCTestCase
@end

@implementation SentryObjCInternalStacktraceApiIntegrationTests

- (void)testStacktraceFromReturnAddresses_shouldReturnFrameForEachAddress
{
    // -- Arrange --
    NSArray<NSNumber *> *addresses = NSThread.callStackReturnAddresses;

    // -- Act --
    SentryObjCStacktrace *stacktrace =
        [SentryObjCSDK.internal.stacktrace stacktraceFromReturnAddresses:addresses];

    // -- Assert --
    XCTAssertEqual(stacktrace.frames.count, addresses.count);
}

- (void)testStacktraceFromReturnAddresses_whenEmpty_shouldReturnNil
{
    // -- Act & Assert --
    XCTAssertNil([SentryObjCSDK.internal.stacktrace stacktraceFromReturnAddresses:@[]]);
}

@end
