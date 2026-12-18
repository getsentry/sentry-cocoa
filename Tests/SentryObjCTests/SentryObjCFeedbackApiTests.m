@import SentryObjC;
@import XCTest;

#import <TargetConditionals.h>

#if TARGET_OS_IOS && SENTRY_OBJC_HAS_UIKIT
@import UIKit;

@interface SentryObjCFeedbackApiTests : XCTestCase
@end

@implementation SentryObjCFeedbackApiTests

- (void)testShow_whenNoPresenter_shouldNotCrash
{
    // -- Act & Assert (no crash) --
    [SentryObjCSDK.feedback show];
}

- (void)testShowWithScreenshot_whenNilScreenshot_shouldNotCrash
{
    // -- Act & Assert (no crash) --
    [SentryObjCSDK.feedback showWithScreenshot:nil];
}

- (void)testShowWithConfigure_whenNoPresenter_shouldNotCrash
{
    // -- Act & Assert (no crash) --
    [SentryObjCSDK.feedback showWithConfigure:^(
        SentryObjCFeedbackConfiguration *configuration) { configuration.animations = NO; }];
}

- (void)testShowWithScreenshotAndConfigure_whenNoPresenter_shouldNotCrash
{
    // -- Act & Assert (no crash) --
    [SentryObjCSDK.feedback showWithScreenshot:nil
                                     configure:^(SentryObjCFeedbackConfiguration *configuration) {
                                         configuration.animations = NO;
                                     }];
}

- (void)testOnShake_whenFeedbackNotConfigured_shouldNotCrash
{
    // -- Act & Assert (no crash) --
    [SentryObjCSDK.feedback enableOnShake];
    [SentryObjCSDK.feedback disableOnShake];
}

@end

#endif
