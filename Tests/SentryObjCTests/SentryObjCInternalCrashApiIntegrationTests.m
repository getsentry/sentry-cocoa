@import SentryObjC;
@import XCTest;

@interface SentryObjCInternalCrashApiIntegrationTests : XCTestCase
@end

@implementation SentryObjCInternalCrashApiIntegrationTests

- (void)tearDown
{
    SentryObjCSDK.internal.crash.enableUnhandledCPPExceptionReporting = YES;
    [SentryObjCSDK close];
    [super tearDown];
}

- (void)testEnableUnhandledCPPExceptionReporting_whenDisabled_shouldRetainValue
{
    // -- Arrange --
    XCTAssertTrue(SentryObjCSDK.internal.crash.enableUnhandledCPPExceptionReporting);

    // -- Act --
    SentryObjCSDK.internal.crash.enableUnhandledCPPExceptionReporting = NO;

    // -- Assert --
    XCTAssertFalse(SentryObjCSDK.internal.crash.enableUnhandledCPPExceptionReporting);
}

@end
