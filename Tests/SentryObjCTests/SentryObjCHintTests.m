@import SentryObjC;
@import XCTest;

@interface SentryObjCHintTests : XCTestCase
@end

@implementation SentryObjCHintTests

- (void)testDerivedValues_whenCreatedByUser_shouldBeFalse
{
    // -- Arrange --
    SentryObjCHint *hint = [[SentryObjCHint alloc] init];

    // -- Act & Assert --
    XCTAssertFalse(hint.isUnhandledException);
#if SENTRY_OBJC_METRICKIT_SUPPORTED
    XCTAssertFalse(hint.isMetricKitEvent);
#endif
}

@end
