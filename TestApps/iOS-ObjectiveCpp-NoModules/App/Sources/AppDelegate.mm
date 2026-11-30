// Uses Sentry from Objective-C++ with CLANG_ENABLE_MODULES=NO via the pure
// ObjC wrapper (SentryObjC). Import the umbrella header to access SentryObjCSDK,
// SentryOptions, sessionReplay, etc. without requiring Swift modules.

#import "AppDelegate.h"
#import <SentryObjC.h>
#import <UIKit/UIKit.h>

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application
    didFinishLaunchingWithOptions:(NSDictionary *)launchOptions
{
    [SentryObjCSDK startWithConfigureOptions:^(SentryObjCOptions *options) {
        options.dsn = @"https://6cc9bae94def43cab8444a99e0031c28@o447951.ingest.sentry.io/5428557";
        options.debug = YES;
        options.tracesSampleRate = @1.0;

#if !SDK_V10
        options.experimental.hangs.enableV3 = YES;
#endif
        options.experimental.hangs.profilingThreshold = [SentryObjCDuration milliseconds:250];
        options.experimental.hangs.profilingSampleInterval = [SentryObjCDuration milliseconds:50];
        options.experimental.hangs.reportingThreshold = [SentryObjCDuration seconds:1];
        options.experimental.hangs.profilingMaxDuration = [SentryObjCDuration seconds:10];
        options.experimental.hangs.beforeSendHang
            = ^SentryObjCEvent *(SentryObjCEvent *event, SentryObjCHint *hint) {
                  // Return nil to drop the report. Attachments are available on hint.attachments.
                  return event;
              };

        options.sessionReplay.sessionSampleRate = 0;
        options.sessionReplay.onErrorSampleRate = 1;
    }];

    // Plain string log
    [[SentryObjCSDK logger] debug:@"App launched"];

    // Format string — values captured as structured template attributes
    NSString *username = @"John";
    NSInteger itemCount = 42;
    [[SentryObjCSDK logger]
        infoWithFormat:@"User %@ processed %ld items", username, (long)itemCount];

    // Format string with extra attributes
    [[SentryObjCSDK logger] debugWithAttributes:@{ @"source" : @"appLaunch" }
                                         format:@"Startup completed in %.2f seconds", 1.234];

    return YES;
}

#pragma mark - UISceneSession lifecycle

- (UISceneConfiguration *)application:(UIApplication *)application
    configurationForConnectingSceneSession:(UISceneSession *)connectingSceneSession
                                   options:(UISceneConnectionOptions *)options
{
    return [[UISceneConfiguration alloc] initWithName:@"Default Configuration"
                                          sessionRole:connectingSceneSession.role];
}

@end
