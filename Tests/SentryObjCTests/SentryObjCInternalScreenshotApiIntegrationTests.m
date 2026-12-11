@import SentryObjC;
@import XCTest;

#import "SentryObjCTestURLSession.h"

#if SENTRY_OBJC_HAS_UIKIT

@interface SentryObjCInternalScreenshotApiIntegrationTests : XCTestCase
@end

@implementation SentryObjCInternalScreenshotApiIntegrationTests

- (void)setUp
{
    [super setUp];
    [SentryObjCSDK startWithConfigureOptions:^(SentryObjCOptions *options) {
        options.dsn = @"https://key@sentry.io/123";
        options.urlSession = SentryObjCTestURLSession.session;
        options.enableCrashHandler = NO;
        options.enableAutoPerformanceTracing = NO;
        options.enableSwizzling = NO;
    }];
}

- (void)tearDown
{
    [SentryObjCSDK close];
    [super tearDown];
}

#    pragma mark - Accessor

- (void)testInternal_screenshot_shouldBeAccessible
{
    // -- Act --
    SentryObjCInternalScreenshotApi *screenshot = SentryObjCSDK.internal.screenshot;

    // -- Assert --
    XCTAssertNotNil(screenshot);
}

#    pragma mark - capture

- (void)testCapture_whenNoWindows_shouldReturnEmptyArray
{
    // -- Act --
    NSArray<NSData *> *result = [SentryObjCSDK.internal.screenshot capture];

    // -- Assert --
    XCTAssertNotNil(result);
    XCTAssertEqual(result.count, 0U);
}

@end

#endif
