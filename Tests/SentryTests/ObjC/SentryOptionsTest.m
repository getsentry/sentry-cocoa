#import "SentryError.h"
#import "SentryOptions+Tests.h"
#import "SentrySDKInternal.h"
#import "SentrySpanInternal.h"
#if SWIFT_PACKAGE
@import SentryTestUtils;
#else
#    import "SentryTestUtils-Swift.h"
#endif
#import <XCTest/XCTest.h>

@interface SentryOptionsTest : XCTestCase

@end

@implementation SentryOptionsTest

- (void)testInitWithDictionary_whenBeforeSendHangIsNativeBlock_shouldSetCallback
{
    // Arrange
    SentryEvent *event = [[SentryEvent alloc] init];
    SentryEvent *replacement = [[SentryEvent alloc] init];
    SentryHint *hint = [[SentryHint alloc] init];
    __block BOOL drop = NO;
    SentryEvent * (^callback)(SentryEvent *, SentryHint *)
        = ^SentryEvent *(SentryEvent *passedEvent, SentryHint *passedHint) {
              XCTAssertEqual(passedEvent, event);
              XCTAssertEqual(passedHint, hint);
              return drop ? nil : replacement;
          };

    // Act
    SentryOptions *options = [self getValidOptions:@{ @"beforeSendHang" : callback }];
    SentryEvent * (^configured)(SentryEvent *, SentryHint *) =
        [SentryTestHangCallback callbackFrom:options];

    // Assert
    XCTAssertNotNil(configured);
    if (configured != nil) {
        XCTAssertEqual(configured(event, hint), replacement);
        drop = YES;
        XCTAssertNil(configured(event, hint));
    }
}

- (void)testEmptyDsn
{
    NSError *error = nil;
    SentryOptions *options = [[SentryOptions alloc] initWithDictionary:@{ }
                                                      didFailWithError:&error];

    XCTAssertNil(options.parsedDsn);
    XCTAssertEqual(NO, options.debug);
    XCTAssertEqual(kSentryErrorInvalidDsnError, error.code);

    [self assertDsnNil:options andError:error];
}

- (void)testInvalidDsnBoolean
{
    NSError *error = nil;
    SentryOptions *options = [[SentryOptions alloc] initWithDictionary:@{ @"dsn" : @YES }
                                                      didFailWithError:&error];

    [self assertDsnNil:options andError:error];
}

- (void)assertDsnNil:(SentryOptions *)options andError:(NSError *)error
{
    XCTAssertNil(options.parsedDsn);
    XCTAssertEqual(NO, options.debug);
    XCTAssertEqual(kSentryErrorInvalidDsnError, error.code);
}

- (void)testInvalidDsn
{
    NSError *error = nil;
    SentryOptions *options =
        [[SentryOptions alloc] initWithDictionary:@{ @"dsn" : @"https://sentry.io" }
                                 didFailWithError:&error];
    XCTAssertEqual(kSentryErrorInvalidDsnError, error.code);
    XCTAssertNil(options);
}

- (void)testInvalidDsnWithNoErrorArgument
{
    SentryOptions *options =
        [[SentryOptions alloc] initWithDictionary:@{ @"dsn" : @"https://sentry.io" }
                                 didFailWithError:nil];
    XCTAssertNil(options);
}

- (void)testRelease
{
    SentryOptions *options = [self getValidOptions:@{ @"release" : @"abc" }];
    XCTAssertEqualObjects(options.releaseName, @"abc");
}

- (void)testSetEmptyRelease
{
    SentryOptions *options = [self getValidOptions:@{ @"release" : @"" }];
    XCTAssertEqualObjects(options.releaseName, @"");
}

- (void)testSetReleaseToNonString
{
    SentryOptions *options = [self getValidOptions:@{ @"release" : @2 }];
    XCTAssertEqualObjects(options.releaseName, [self buildDefaultReleaseName]);
}

- (void)testNoReleaseSetUsesDefault
{
    SentryOptions *options = [self getValidOptions:@{ }];
    XCTAssertEqualObjects(options.releaseName, [self buildDefaultReleaseName]);
}

- (NSString *)buildDefaultReleaseName
{
    NSDictionary *infoDict = [[NSBundle mainBundle] infoDictionary];
    return [NSString stringWithFormat:@"%@@%@+%@", infoDict[@"CFBundleIdentifier"],
        infoDict[@"CFBundleShortVersionString"], infoDict[@"CFBundleVersion"]];
}

#if TARGET_OS_OSX && !SENTRY_NO_UI_FRAMEWORK
- (void)testEnableReportingUncaughtNSExceptions
{
    [self testBooleanField:@"enableUncaughtNSExceptionReporting" defaultValue:NO];
}
#endif // TARGET_OS_OSX && !SENTRY_NO_UI_FRAMEWORK

- (void)testEnvironment
{
    SentryOptions *options = [self getValidOptions:@{ }];
    XCTAssertEqualObjects(options.environment, [SentryOptions defaultEnvironment]);

    options = [self getValidOptions:@{ @"environment" : @"xxx" }];
    XCTAssertEqualObjects(options.environment, @"xxx");
}

- (void)testDist
{
    SentryOptions *options = [self getValidOptions:@{ }];
    XCTAssertNil(options.dist);

    options = [self getValidOptions:@{ @"dist" : @"hhh" }];
    XCTAssertEqualObjects(options.dist, @"hhh");
}

- (void)testValidDebug
{
    [self testDebugWith:@YES expected:YES];
    [self testDebugWith:@"YES" expected:YES];
    [self testDebugWith:@(YES) expected:YES];
}

- (void)testInvalidDebug
{
    [self testDebugWith:@"Invalid" expected:NO];
    [self testDebugWith:@NO expected:NO];
    [self testDebugWith:@(NO) expected:NO];
}

- (void)testDebugWith:(NSObject *)debugValue expected:(BOOL)expectedDebugValue
{
    NSError *error = nil;
    SentryOptions *options = [[SentryOptions alloc] initWithDictionary:@{
        @"dsn" : @"https://username:password@sentry.io/1",
        @"debug" : debugValue
    }
                                                      didFailWithError:&error];

    XCTAssertNil(error);
    XCTAssertEqual(expectedDebugValue, options.debug);
}

- (void)testValidDiagnosticLevel
{
    [self testDiagnosticlevelWith:@"none" expected:kSentryLevelNone];
    [self testDiagnosticlevelWith:@"debug" expected:kSentryLevelDebug];
    [self testDiagnosticlevelWith:@"info" expected:kSentryLevelInfo];
    [self testDiagnosticlevelWith:@"warning" expected:kSentryLevelWarning];
    [self testDiagnosticlevelWith:@"error" expected:kSentryLevelError];
    [self testDiagnosticlevelWith:@"fatal" expected:kSentryLevelFatal];
}

- (void)testInvalidDiagnosticLevel
{
#if SDK_V10
    SentryLevel defaultDiagnosticLevel = kSentryLevelWarning;
#else
    SentryLevel defaultDiagnosticLevel = kSentryLevelDebug;
#endif // SDK_V10
    [self testDiagnosticlevelWith:@"fatala" expected:defaultDiagnosticLevel];
    [self testDiagnosticlevelWith:@(YES) expected:defaultDiagnosticLevel];
}

- (void)testDiagnosticlevelWith:(NSObject *)level expected:(SentryLevel)expected
{
    SentryOptions *options = [self getValidOptions:@{ @"diagnosticLevel" : level }];

    XCTAssertEqual(expected, options.diagnosticLevel);
}

#if !TARGET_OS_WATCH
#    if !SDK_V10
- (void)testEnableSigtermReporting
{
    [self testBooleanField:@"enableSigtermReporting" defaultValue:NO];
}
#    endif // !SDK_V10
#endif // !TARGET_OS_WATCH

- (void)testValidEnabled
{
    [self testEnabledWith:@YES expected:YES];
    [self testEnabledWith:@"YES" expected:YES];
    [self testEnabledWith:@(YES) expected:YES];
}

- (void)testInvalidEnabled
{
    [self testEnabledWith:@"Invalid" expected:NO];
    [self testEnabledWith:@NO expected:NO];
    [self testEnabledWith:@(NO) expected:NO];
}

- (void)testEnabledWith:(NSObject *)enabledValue expected:(BOOL)expectedValue
{
    SentryOptions *options = [self getValidOptions:@{ @"enabled" : enabledValue }];

    XCTAssertEqual(expectedValue, options.enabled);
}

- (void)testMaxBreadcrumbs
{
    NSNumber *maxBreadcrumbs = @20;

    SentryOptions *options = [self getValidOptions:@{ @"maxBreadcrumbs" : maxBreadcrumbs }];

    XCTAssertEqual([maxBreadcrumbs unsignedIntValue], options.maxBreadcrumbs);
}

#if SDK_V10
- (void)testInitWithDictionary_whenUnhandledCPPExceptionsV2IsConfigured_shouldApplyValue
{
    [self testBooleanField:@"enableUnhandledCPPExceptionsV2" defaultValue:NO];
}
#else
- (void)testInitWithDictionary_whenUnhandledCPPExceptionsV2IsEnabled_shouldEnableExperimentalOption
{
    // -- Arrange --
    NSDictionary *dictionary = @{ @"enableUnhandledCPPExceptionsV2" : @YES };

    // -- Act --
    SentryOptions *options = [self getValidOptions:dictionary];

    // -- Assert --
    XCTAssertTrue(options.experimental.enableUnhandledCPPExceptionsV2);
}
#endif // SDK_V10

- (void)testInitWithDictionary_whenFileManagerSwizzlingIsConfigured_shouldApplyValue
{
#if SDK_V10
    [self testBooleanField:@"enableFileManagerSwizzling" defaultValue:YES];
#else
    [self testBooleanField:@"enableFileManagerSwizzling" defaultValue:NO];
#endif // SDK_V10
}

- (void)testEnableNetworkBreadcrumbs
{
    [self testBooleanField:@"enableNetworkBreadcrumbs"];
}

#if !SDK_V10
- (void)testEnableLogs
{
    [self testBooleanField:@"enableLogs" defaultValue:NO];
}
#endif // !SDK_V10

#if !SDK_V10
- (void)testEnableMetrics
{
    [self testBooleanField:@"enableMetrics" defaultValue:YES];
}
#endif // !SDK_V10

- (void)testEnableAutoBreadcrumbTracking
{
    [self testBooleanField:@"enableAutoBreadcrumbTracking"];
}

- (void)testEnablePropagateTraceparent
{
    [self testBooleanField:@"enablePropagateTraceparent" defaultValue:NO];
}

- (void)testEnableCoreDataTracking
{
    [self testBooleanField:@"enableCoreDataTracing" defaultValue:YES];
}

- (void)testEnableGraphQLOperationTracking
{
    [self testBooleanField:@"enableGraphQLOperationTracking" defaultValue:NO];
}

- (void)testSendClientReports
{
    [self testBooleanField:@"sendClientReports" defaultValue:YES];
}

- (void)testDefaultMaxBreadcrumbs
{
    SentryOptions *options = [self getValidOptions:@{ }];

    XCTAssertEqual([@100 unsignedIntValue], options.maxBreadcrumbs);
}

- (void)testMaxBreadcrumbsGarbage
{
    SentryOptions *options = [self getValidOptions:@{ @"maxBreadcrumbs" : self }];

    XCTAssertEqual(100, options.maxBreadcrumbs);
}

- (void)testMaxFeatureFlags
{
    NSNumber *maxFeatureFlags = @2000;

    SentryOptions *options = [self getValidOptions:@{ @"maxFeatureFlags" : maxFeatureFlags }];

    XCTAssertEqual([maxFeatureFlags unsignedIntValue], options.maxFeatureFlags);
}

- (void)testDefaultMaxFeatureFlags
{
    SentryOptions *options = [self getValidOptions:@{ }];

    XCTAssertEqual([@100 unsignedIntValue], options.maxFeatureFlags);
}

- (void)testMaxFeatureFlagsGarbage
{
    SentryOptions *options = [self getValidOptions:@{ @"maxFeatureFlags" : self }];

    XCTAssertEqual(100, options.maxFeatureFlags);
}

- (void)testMaxCacheItems
{
    NSNumber *maxCacheItems = @20;

    SentryOptions *options = [self getValidOptions:@{ @"maxCacheItems" : maxCacheItems }];

    XCTAssertEqual([maxCacheItems unsignedIntValue], options.maxCacheItems);
}

- (void)testMaxCacheItemsGarbage
{
    SentryOptions *options = [self getValidOptions:@{ @"maxCacheItems" : self }];

    XCTAssertEqual(30, options.maxCacheItems);
}

- (void)testDefaultMaxCacheItems
{
    SentryOptions *options = [self getValidOptions:@{ }];

    XCTAssertEqual([@30 unsignedIntValue], options.maxCacheItems);
}

- (void)testCacheDirectoryPath
{
    SentryOptions *options = [self getValidOptions:@{ @"cacheDirectoryPath" : @"abc" }];
    XCTAssertEqualObjects(options.cacheDirectoryPath, @"abc");

    SentryOptions *options2 = [self getValidOptions:@{ @"cacheDirectoryPath" : @"" }];
    XCTAssertEqualObjects(options2.cacheDirectoryPath, @"");

    SentryOptions *options3 = [self getValidOptions:@{ @"cacheDirectoryPath" : @2 }];
    XCTAssertEqualObjects(options3.cacheDirectoryPath, [self getDefaultCacheDirectoryPath]);
}

- (NSString *)getDefaultCacheDirectoryPath
{
    return NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES)
        .firstObject;
}

- (void)testBeforeSend
{
    __block BOOL called = false;
    SentryBeforeSendEventCallback callback = ^(SentryEvent *event) {
        called = true;
        return event;
    };
    SentryOptions *options = [self getValidOptions:@{ @"beforeSend" : callback }];
    options.beforeSend([[SentryEvent alloc] init]);

    XCTAssertTrue(called);
}

- (void)testDefaultBeforeSend
{
    SentryOptions *options = [self getValidOptions:@{ }];

    XCTAssertNil(options.beforeSend);
}

- (void)testGarbageBeforeSend_ReturnsNil
{
    SentryOptions *options = [self getValidOptions:@{ @"beforeSend" : @"fault" }];

    XCTAssertNil(options.beforeSend);
}

- (void)testNSNullBeforeSend_ReturnsNil
{
    SentryOptions *options = [self getValidOptions:@{ @"beforeSend" : [NSNull null] }];

    XCTAssertFalse([options.beforeSend isEqual:[NSNull null]]);
}

typedef SentryLog *_Nullable (^SentryBeforeSendLogCallback)(SentryLog *_Nonnull log);
- (void)testBeforeSendLog
{
    __block BOOL called = false;
    SentryBeforeSendLogCallback callback = ^(SentryLog *log) {
        called = true;
        return log;
    };
    SentryOptions *options = [self getValidOptions:@{ @"beforeSendLog" : callback }];
    // Not calling `init` here because it is not available in ObjC, but it doesn't matter because
    // the object is not used in the stub callback;
    options.beforeSendLog([SentryLog alloc]);

    XCTAssertTrue(called);
}

- (void)testDefaultBeforeSendLog
{
    SentryOptions *options = [self getValidOptions:@{ }];

    XCTAssertNil(options.beforeSendLog);
}

- (void)testGarbageBeforeSendLog_ReturnsNil
{
    SentryOptions *options = [self getValidOptions:@{ @"beforeSendLog" : @"fault" }];

    XCTAssertNil(options.beforeSendLog);
}

- (void)testBeforeSendSpan
{
    __block BOOL called = false;
    SentryBeforeSendSpanCallback callback = ^(id<SentrySpan> span) {
        called = true;
        return span;
    };
    SentryOptions *options = [self getValidOptions:@{ @"beforeSendSpan" : callback }];
    options.beforeSendSpan([[SentrySpanInternal alloc]
        initWithContext:[[SentrySpanContext alloc] initWithOperation:@""]
#if SENTRY_HAS_UIKIT
          framesTracker:NULL
#endif
    ]);

    XCTAssertTrue(called);
}

- (void)testDefaultBeforeSendSpan
{
    SentryOptions *options = [self getValidOptions:@{ }];

    XCTAssertNil(options.beforeSendSpan);
}

- (void)testBeforeBreadcrumb
{
    __block BOOL called = false;
    SentryBeforeBreadcrumbCallback callback = ^(SentryBreadcrumb *breadcrumb) {
        called = true;
        return breadcrumb;
    };
    SentryOptions *options = [self getValidOptions:@{ @"beforeBreadcrumb" : callback }];
    options.beforeBreadcrumb([[SentryBreadcrumb alloc] init]);

    XCTAssertTrue(called);
}

- (void)testDefaultBeforeBreadcrumb
{
    SentryOptions *options = [self getValidOptions:@{ }];

    XCTAssertNil(options.beforeBreadcrumb);
}

- (void)testBeforeCaptureScreenshot
{
    __block BOOL called = false;
    SentryBeforeCaptureScreenshotCallback callback = ^(SentryEvent *event) {
        called = true;
        if (event.level == kSentryLevelFatal) {
            return NO;
        }
        return NO;
    };
    SentryOptions *options = [self getValidOptions:@{ @"beforeCaptureScreenshot" : callback }];
    options.beforeCaptureScreenshot([[SentryEvent alloc] init]);

    XCTAssertTrue(called);
}

- (void)testDefaultBeforeCaptureScreenshot
{
    SentryOptions *options = [self getValidOptions:@{ }];

    XCTAssertNil(options.beforeCaptureScreenshot);
}

- (void)testBeforeCaptureViewHierarchy
{
    __block BOOL called = false;
    SentryBeforeCaptureScreenshotCallback callback = ^(SentryEvent *event) {
        called = true;
        if (event.level == kSentryLevelFatal) {
            return NO;
        }
        return NO;
    };
    SentryOptions *options = [self getValidOptions:@{ @"beforeCaptureViewHierarchy" : callback }];
    options.beforeCaptureViewHierarchy([[SentryEvent alloc] init]);

    XCTAssertTrue(called);
}

- (void)testDefaultBeforeCaptureViewHierarchy
{
    SentryOptions *options = [self getValidOptions:@{ }];

    XCTAssertNil(options.beforeCaptureViewHierarchy);
}

- (void)testTracePropagationTargets
{
    SentryOptions *options =
        [self getValidOptions:@{ @"tracePropagationTargets" : @[ @"localhost" ] }];

    XCTAssertEqual(options.tracePropagationTargets.count, 1);
    XCTAssertEqual(options.tracePropagationTargets[0], @"localhost");
}

- (void)testTracePropagationTargetsInvalidInstanceDoesntCrash
{
    SentryOptions *options = [self getValidOptions:@{ @"tracePropagationTargets" : @[ @YES ] }];

    XCTAssertEqual(options.tracePropagationTargets.count, 1);
    XCTAssertEqual(options.tracePropagationTargets[0], @YES);
}

- (void)testFailedRequestTargets
{
    SentryOptions *options =
        [self getValidOptions:@{ @"failedRequestTargets" : @[ @"localhost" ] }];

    XCTAssertEqual(options.failedRequestTargets.count, 1);
    XCTAssertEqual(options.failedRequestTargets[0], @"localhost");
}

- (void)testFailedRequestTargetsInvalidInstanceDoesntCrash
{
    SentryOptions *options = [self getValidOptions:@{ @"failedRequestTargets" : @[ @YES ] }];

    XCTAssertEqual(options.failedRequestTargets.count, 1);
    XCTAssertEqual(options.failedRequestTargets[0], @YES);
}

- (void)testEnableCaptureFailedRequests
{
    [self testBooleanField:@"enableCaptureFailedRequests" defaultValue:YES];
}

- (void)testEnableTimeToFullDisplayTracing
{
    [self testBooleanField:@"enableTimeToFullDisplayTracing" defaultValue:NO];
}

- (void)testFailedRequestStatusCodes
{
    SentryHttpStatusCodeRange *httpStatusCodeRange =
        [[SentryHttpStatusCodeRange alloc] initWithMin:400 max:599];
    SentryOptions *options =
        [self getValidOptions:@{ @"failedRequestStatusCodes" : @[ httpStatusCodeRange ] }];

    XCTAssertEqual(options.failedRequestStatusCodes.count, 1);
    XCTAssertEqual(options.failedRequestStatusCodes[0].min, 400);
    XCTAssertEqual(options.failedRequestStatusCodes[0].max, 599);
}

- (void)testGarbageBeforeBreadcrumb_ReturnsNil
{
    SentryOptions *options = [self getValidOptions:@{ @"beforeBreadcrumb" : @"fault" }];

    XCTAssertEqual(nil, options.beforeBreadcrumb);
}

#if !SDK_V10
#    pragma clang diagnostic push
#    pragma clang diagnostic ignored "-Wdeprecated-declarations"
- (void)testOnCrashedLastRun
{
    __block BOOL onCrashedLastRunCalled = NO;
    SentryOnCrashedLastRunCallback callback = ^(SentryEvent *event) {
        onCrashedLastRunCalled = YES;
        XCTAssertNotNil(event);
    };
    SentryOptions *options = [self getValidOptions:@{ @"onCrashedLastRun" : callback }];

    options.onCrashedLastRun([[SentryEvent alloc] init]);

    XCTAssertTrue(onCrashedLastRunCalled);
}

- (void)testDefaultOnCrashedLastRun
{
    SentryOptions *options = [self getValidOptions:@{ }];

    XCTAssertNil(options.onCrashedLastRun);
}

- (void)testGarbageOnCrashedLastRun_ReturnsNil
{
    SentryOptions *options = [self getValidOptions:@{ @"onCrashedLastRun" : @"fault" }];

    XCTAssertNil(options.onCrashedLastRun);
}
#    pragma clang diagnostic pop
#endif

- (void)testOnLastRunStatus
{
    void (^callback)(NSInteger, SentryEvent *_Nullable)
        = ^(__unused NSInteger status, __unused SentryEvent *_Nullable event) { };
    SentryOptions *options = [self getValidOptions:@{ @"onLastRunStatusDetermined" : callback }];

    XCTAssertNotNil(options.onLastRunStatusDetermined);
}

- (void)testDefaultOnLastRunStatus
{
    SentryOptions *options = [self getValidOptions:@{ }];

    XCTAssertNil(options.onLastRunStatusDetermined);
}

- (void)testGarbageOnLastRunStatus_ReturnsNil
{
    SentryOptions *options = [self getValidOptions:@{ @"onLastRunStatusDetermined" : @"fault" }];

    XCTAssertNil(options.onLastRunStatusDetermined);
}

- (void)testSampleRateWithDict
{
    NSNumber *sampleRate = @0.1;
    SentryOptions *options = [self getValidOptions:@{ @"sampleRate" : sampleRate }];
    XCTAssertEqual(sampleRate, options.sampleRate);
}

- (void)testSampleRate_SetToNil
{
    SentryOptions *options = [[SentryOptions alloc] init];
    options.sampleRate = nil;
    XCTAssertEqual(options.sampleRate.doubleValue, 0);
}

- (void)testSampleRateLowerBound
{
    SentryOptions *options = [[SentryOptions alloc] init];
    options.sampleRate = @0.5;

    NSNumber *sampleRateLowerBound = @0;
    options.sampleRate = sampleRateLowerBound;
    XCTAssertEqual(sampleRateLowerBound, options.sampleRate);

    options.sampleRate = @0.5;

    NSNumber *sampleRateTooLow = @-0.01;
    options.sampleRate = sampleRateTooLow;
    XCTAssertEqual((@1).floatValue, options.sampleRate.floatValue);
}

- (void)testSampleRateUpperBound
{
    SentryOptions *options = [[SentryOptions alloc] init];
    options.sampleRate = @0.5;

    NSNumber *upperBound = @1;
    options.sampleRate = upperBound;
    XCTAssertEqual(upperBound, options.sampleRate);

    options.sampleRate = @0.5;

    NSNumber *tooHigh = @1.01;
    options.sampleRate = tooHigh;
    XCTAssertEqual((@1).floatValue, options.sampleRate.floatValue);
}

- (void)testSampleRateNotSet
{
    SentryOptions *options = [self getValidOptions:@{ }];

    XCTAssertEqual((@1).floatValue, options.sampleRate.floatValue);
}

- (void)testEnableAutoSessionTracking
{
    [self testBooleanField:@"enableAutoSessionTracking"];
}

- (void)testEnableWatchdogTerminationTracking
{
    [self testBooleanField:@"enableWatchdogTerminationTracking"];
}

- (void)testSessionTrackingIntervalMillis
{
    NSNumber *sessionTracking = @2000;
    SentryOptions *options =
        [self getValidOptions:@{ @"sessionTrackingIntervalMillis" : sessionTracking }];

    XCTAssertEqual([sessionTracking unsignedIntValue], options.sessionTrackingIntervalMillis);
}

- (void)testDefaultSessionTrackingIntervalMillis
{
    SentryOptions *options = [self getValidOptions:@{ }];

    XCTAssertEqual([@30000 unsignedIntValue], options.sessionTrackingIntervalMillis);
}

- (void)testAttachStackTrace
{
    [self testBooleanField:@"attachStacktrace"];
}

- (void)testEnableIOTracking
{
    [self testBooleanField:@"enableFileIOTracing" defaultValue:YES];
}

- (void)testEmptyConstructorSetsDefaultValues
{
    SentryOptions *options = [[SentryOptions alloc] init];
    XCTAssertNil(options.parsedDsn);
    [self assertDefaultValues:options];
}

- (void)testNSNull_SetsDefaultValue
{
    SentryOptions *options = [[SentryOptions alloc] initWithDictionary:@{
        @"urlSession" : [NSNull null],
        @"dsn" : [NSNull null],
        @"enabled" : [NSNull null],
        @"debug" : [NSNull null],
        @"diagnosticLevel" : [NSNull null],
        @"release" : [NSNull null],
        @"environment" : [NSNull null],
        @"dist" : [NSNull null],
        @"maxBreadcrumbs" : [NSNull null],
        @"enableNetworkBreadcrumbs" : [NSNull null],
        @"maxCacheItems" : [NSNull null],
        @"cacheDirectoryPath" : [NSNull null],
        @"beforeSend" : [NSNull null],
        @"beforeSendLog" : [NSNull null],
        @"beforeBreadcrumb" : [NSNull null],
#if !SDK_V10
        @"onCrashedLastRun" : [NSNull null],
#endif
        @"integrations" : [NSNull null],
        @"sampleRate" : [NSNull null],
        @"enableAutoSessionTracking" : [NSNull null],
        @"enableOutOfMemoryTracking" : [NSNull null],
        @"sessionTrackingIntervalMillis" : [NSNull null],
        @"attachStacktrace" : [NSNull null],
        @"maxAttachmentSize" : [NSNull null],
#if !SDK_V10
        @"sendDefaultPii" : [NSNull null],
#endif // !SDK_V10
        @"enableAutoPerformanceTracing" : [NSNull null],
#if SENTRY_HAS_UIKIT
        @"enableUIViewControllerTracing" : [NSNull null],
        @"attachScreenshot" : [NSNull null],
        @"sessionReplay" : [NSNull null],
#endif // SENTRY_HAS_UIKIT
#if !SDK_V10
        @"enableAppHangTracking" : [NSNull null],
#endif // !SDK_V10
        @"appHangTimeoutInterval" : [NSNull null],
        @"enableNetworkTracking" : [NSNull null],
        @"enableAutoBreadcrumbTracking" : [NSNull null],
        @"tracesSampleRate" : [NSNull null],
        @"tracesSampler" : [NSNull null],
#if SENTRY_TARGET_PROFILING_SUPPORTED
        @"profilesSampleRate" : [NSNull null],
        @"profilesSampler" : [NSNull null],
#endif // SENTRY_TARGET_PROFILING_SUPPORTED
        @"inAppIncludes" : [NSNull null],
        @"urlSessionDelegate" : [NSNull null],
        @"enableSwizzling" : [NSNull null],
        @"swizzleClassNameExcludes" : [NSNull null],
        @"enableIOTracking" : [NSNull null],
        @"sdk" : [NSNull null],
        @"enableCaptureFailedRequests" : [NSNull null],
        @"failedRequestStatusCodes" : [NSNull null],
        @"enableTimeToFullDisplayTracing" : [NSNull null],
        @"enableTracing" : [NSNull null],
        @"swiftAsyncStacktraces" : [NSNull null],
#if SDK_V10
        @"dataCollection" : [NSNull null],
#endif // SDK_V10
        @"spotlightUrl" : [NSNull null]
    }
                                                      didFailWithError:nil];

    XCTAssertNil(options.parsedDsn);
    [self assertDefaultValues:options];
}

- (void)assertDefaultValues:(SentryOptions *)options
{
    XCTAssertEqual(YES, options.enabled);
    XCTAssertEqual(2.0, options.shutdownTimeInterval);
    XCTAssertEqual(NO, options.debug);
#if SDK_V10
    XCTAssertEqual(kSentryLevelWarning, options.diagnosticLevel);
#else
    XCTAssertEqual(kSentryLevelDebug, options.diagnosticLevel);
#endif // SDK_V10
    XCTAssertEqualObjects(options.environment, [SentryOptions defaultEnvironment]);
    XCTAssertNil(options.dist);
    XCTAssertEqual(100, options.maxBreadcrumbs);
    XCTAssertTrue(options.enableNetworkBreadcrumbs);
    XCTAssertEqual(30, options.maxCacheItems);

    XCTAssertTrue([[self getDefaultCacheDirectoryPath] isEqualToString:options.cacheDirectoryPath]);
    XCTAssertNil(options.beforeSend);
    XCTAssertNil(options.beforeBreadcrumb);
#if !SDK_V10
#    pragma clang diagnostic push
#    pragma clang diagnostic ignored "-Wdeprecated-declarations"
    XCTAssertNil(options.onCrashedLastRun);
#    pragma clang diagnostic pop
#endif
    XCTAssertNil(options.onLastRunStatusDetermined);
    XCTAssertEqual(1.0, options.sampleRate.floatValue);
    XCTAssertEqual(YES, options.enableAutoSessionTracking);
    XCTAssertEqual(YES, options.enableWatchdogTerminationTracking);
    XCTAssertEqual([@30000 unsignedIntValue], options.sessionTrackingIntervalMillis);
    XCTAssertEqual(YES, options.attachStacktrace);
    XCTAssertEqual(200 * 1024 * 1024, options.maxAttachmentSize);
#if !SDK_V10
    XCTAssertEqual(NO, options.sendDefaultPii);
#endif // !SDK_V10
    XCTAssertTrue(options.enableAutoPerformanceTracing);
#if SENTRY_HAS_UIKIT
    XCTAssertTrue(options.enableUIViewControllerTracing);
    XCTAssertFalse(options.attachScreenshot);
    XCTAssertEqual(3.0, options.idleTimeout);
    XCTAssertEqual(options.enableUserInteractionTracing, YES);
    XCTAssertEqual(options.enablePreWarmedAppStartTracing, YES);
    XCTAssertEqual(options.attachViewHierarchy, NO);
    XCTAssertEqual(options.reportAccessibilityIdentifier, YES);
#    if SENTRY_TARGET_REPLAY_SUPPORTED
    XCTAssertEqual(options.sessionReplay.onErrorSampleRate, 0);
    XCTAssertEqual(options.sessionReplay.sessionSampleRate, 0);
#    endif // SENTRY_TARGET_REPLAY_SUPPORTED
#endif // SENTRY_HAS_UIKIT
#if !SDK_V10
    XCTAssertTrue(options.enableAppHangTracking);
#endif // !SDK_V10
    XCTAssertEqual(options.appHangTimeoutInterval, 2);
    XCTAssertEqual(YES, options.enableNetworkTracking);
    XCTAssertNil(options.tracesSampleRate);
    XCTAssertNil(options.tracesSampler);
    XCTAssertEqualObjects([self getDefaultInAppIncludes], options.inAppIncludes);
    XCTAssertNil(options.urlSessionDelegate);
    XCTAssertNil(options.urlSession);
    XCTAssertEqual(YES, options.enableSwizzling);
    XCTAssertEqualObjects([[NSSet alloc] init], options.swizzleClassNameExcludes);
    XCTAssertEqual(YES, options.enableFileIOTracing);
    XCTAssertEqual(YES, options.enableAutoBreadcrumbTracking);
#if SDK_V10
    XCTAssertTrue(options.swiftAsyncStacktraces);
#else
    XCTAssertFalse(options.swiftAsyncStacktraces);
#endif // SDK_V10

#if SENTRY_HAS_METRIC_KIT
#    if !SDK_V10
    XCTAssertEqual(NO, options.enableMetricKit);
#    endif // !SDK_V10
    XCTAssertEqual(NO, options.enableMetricKitRawPayload);
#endif // SENTRY_HAS_METRIC_KIT

    NSRegularExpression *regexTrace = options.tracePropagationTargets[0];
    XCTAssertTrue([regexTrace.pattern isEqualToString:@".*"]);

    NSRegularExpression *regexRequests = options.failedRequestTargets[0];
    XCTAssertTrue([regexRequests.pattern isEqualToString:@".*"]);

    XCTAssertEqual(YES, options.enableCaptureFailedRequests);

    SentryHttpStatusCodeRange *range = options.failedRequestStatusCodes[0];
    XCTAssertEqual(500, range.min);
    XCTAssertEqual(599, range.max);

    XCTAssertFalse(options.enableTimeToFullDisplayTracing);

    XCTAssertTrue([options.spotlightUrl isEqualToString:@"http://localhost:8969/stream"]);
}

- (void)testSetValidDsn
{
    NSString *dsnAsString = @"https://username:password@sentry.io/1";
    SentryOptions *options = [[SentryOptions alloc] init];
    options.dsn = dsnAsString;
    options.enabled = NO;

    SentryDsn *dsn = [[SentryDsn alloc] initWithString:dsnAsString didFailWithError:nil];

    XCTAssertEqual(dsnAsString, options.dsn);
    XCTAssertTrue([dsn.url.absoluteString isEqualToString:options.parsedDsn.url.absoluteString]);
    XCTAssertEqual(NO, options.enabled);
}

- (void)testSetNilDsn
{
    SentryOptions *options = [[SentryOptions alloc] init];

    [options setDsn:nil];
    XCTAssertNil(options.dsn);
    XCTAssertNil(options.parsedDsn);
    XCTAssertEqual(YES, options.enabled);
}

- (void)testSetInvalidValidDsn
{
    SentryOptions *options = [[SentryOptions alloc] init];

    [options setDsn:@"https://username:passwordsentry.io/1"];
    XCTAssertNil(options.dsn);
    XCTAssertNil(options.parsedDsn);
    XCTAssertEqual(YES, options.enabled);
}

#if TARGET_OS_OSX
- (void)testDsnViaEnvironment
{
    setenv("SENTRY_DSN", "https://username:password@sentry.io/1", 1);
    SentryOptions *options = [[SentryOptions alloc] init];
    XCTAssertEqualObjects(options.dsn, @"https://username:password@sentry.io/1");
    XCTAssertNotNil(options.parsedDsn);
    setenv("SENTRY_DSN", "", 1);
}

- (void)testInvalidDsnViaEnvironment
{
    setenv("SENTRY_DSN", "foo_bar", 1);
    SentryOptions *options = [[SentryOptions alloc] init];
    XCTAssertNil(options.dsn);
    XCTAssertNil(options.parsedDsn);
    XCTAssertEqual(options.enabled, YES);
    setenv("SENTRY_DSN", "", 1);
}
#endif // TARGET_OS_OSX

- (void)testMaxAttachmentSize
{
    NSNumber *maxAttachmentSize = @21;
    SentryOptions *options = [self getValidOptions:@{ @"maxAttachmentSize" : maxAttachmentSize }];

    XCTAssertEqual([maxAttachmentSize unsignedIntValue], options.maxAttachmentSize);
}

- (void)testDefaultMaxAttachmentSize
{
    SentryOptions *options = [self getValidOptions:@{ }];

    XCTAssertEqual(200 * 1024 * 1024, options.maxAttachmentSize);
}

#if !SDK_V10
- (void)testSendDefaultPii
{
    [self testBooleanField:@"sendDefaultPii" defaultValue:NO];
}
#endif // !SDK_V10

- (void)testEnableAutoPerformanceTracing
{
    [self testBooleanField:@"enableAutoPerformanceTracing"];
}

- (void)testEnablePersistingTracesWhenCrashing
{
    [self testBooleanField:@"enablePersistingTracesWhenCrashing" defaultValue:NO];
}

#if SENTRY_HAS_UIKIT
- (void)testEnableUIViewControllerTracing
{
    [self testBooleanField:@"enableUIViewControllerTracing"];
}

- (void)testAttachScreenshot
{
    [self testBooleanField:@"attachScreenshot" defaultValue:NO];
}

- (void)testReportAccessibilityIdentifier
{
    [self testBooleanField:@"reportAccessibilityIdentifier" defaultValue:YES];
}

- (void)testEnableUserInteractionTracing
{
    [self testBooleanField:@"enableUserInteractionTracing" defaultValue:YES];
}

- (void)testEnableFileIOTracing
{
    [self testBooleanField:@"enableFileIOTracing" defaultValue:YES];
}

- (void)testShutdownTimeInterval
{
    NSNumber *shutdownTimeInterval = @2.1;
    SentryOptions *options =
        [self getValidOptions:@{ @"shutdownTimeInterval" : shutdownTimeInterval }];

    XCTAssertEqual([shutdownTimeInterval doubleValue], options.shutdownTimeInterval);
}

- (void)testIdleTimeout
{
    NSNumber *idleTimeout = @2.1;
    SentryOptions *options = [self getValidOptions:@{ @"idleTimeout" : idleTimeout }];

    XCTAssertEqual([idleTimeout doubleValue], options.idleTimeout);
}

- (void)testEnablePreWarmedAppStartTracking
{
    [self testBooleanField:@"enablePreWarmedAppStartTracing" defaultValue:YES];
}

#    if SENTRY_TARGET_REPLAY_SUPPORTED
- (void)testSessionReplaySettingsInit
{
    if (@available(iOS 16.0, tvOS 16.0, *)) {
        SentryOptions *options = [self getValidOptions:@{
            @"sessionReplay" : @ { @"sessionSampleRate" : @2, @"errorSampleRate" : @4 }
        }];
        XCTAssertEqual(options.sessionReplay.sessionSampleRate, 2);
        XCTAssertEqual(options.sessionReplay.onErrorSampleRate, 4);
    }
}

- (void)testSessionReplaySettingsDefaults
{
    if (@available(iOS 16.0, tvOS 16.0, *)) {
        SentryOptions *options = [self getValidOptions:@{ @"sessionReplayOptions" : @ { } }];
        XCTAssertEqual(options.sessionReplay.sessionSampleRate, 0);
        XCTAssertEqual(options.sessionReplay.onErrorSampleRate, 0);
    }
}
#    endif // SENTRY_TARGET_REPLAY_SUPPORTED
#endif // SENTRY_HAS_UIKIT

#if SENTRY_HAS_METRIC_KIT

#    if !SDK_V10
- (void)testEnableMetricKit
{
    [self testBooleanField:@"enableMetricKit" defaultValue:NO];
}
#    endif // !SDK_V10

- (void)testenableMetricKitRawPayload
{
    [self testBooleanField:@"enableMetricKitRawPayload" defaultValue:NO];
}
#endif // SENTRY_HAS_METRIC_KIT

#if !SDK_V10
- (void)testEnableAppHangTracking
{
    [self testBooleanField:@"enableAppHangTracking" defaultValue:YES];
}
#endif // !SDK_V10

#if SENTRY_UIKIT_AVAILABLE && !SDK_V10

- (void)testEnableReportNonFullyBlockingAppHangs
{
    [self testBooleanField:@"enableReportNonFullyBlockingAppHangs" defaultValue:YES];
}

#endif // SENTRY_UIKIT_AVAILABLE && !SDK_V10

- (void)testDefaultAppHangsTimeout
{
    SentryOptions *options = [self getValidOptions:@{ }];
    XCTAssertEqual(2, options.appHangTimeoutInterval);
}

- (void)testAppHangsTimeout_WhenPositive_KeepsValue
{
    SentryOptions *options = [self getValidOptions:@{ @"appHangTimeoutInterval" : @4.5 }];
    XCTAssertEqual(4.5, options.appHangTimeoutInterval);
}

- (void)testAppHangsTimeout_WhenZero_ResetsToDefault
{
    SentryOptions *options = [self getValidOptions:@{ @"appHangTimeoutInterval" : @0 }];
    XCTAssertEqual(2, options.appHangTimeoutInterval);
}

- (void)testAppHangsTimeout_WhenNegative_ResetsToDefault
{
    SentryOptions *options = [self getValidOptions:@{ @"appHangTimeoutInterval" : @-1 }];
    XCTAssertEqual(2, options.appHangTimeoutInterval);
}

- (void)testAppHangsTimeout_WhenSetToZero_ResetsToDefault
{
    SentryOptions *options = [self getValidOptions:@{ }];
    options.appHangTimeoutInterval = 0;
    XCTAssertEqual(2, options.appHangTimeoutInterval);
}

- (void)testEnableNetworkTracking
{
    [self testBooleanField:@"enableNetworkTracking"];
}

- (void)testEnableSwizzling
{
    [self testBooleanField:@"enableSwizzling"];
}

- (void)testSwizzleClassNameExcludes
{
    NSSet<NSString *> *expected = [NSSet setWithObjects:@"Sentry", nil];
    NSSet *swizzleClassNameExcludes = [NSSet setWithObjects:@"Sentry", @2, nil];

    SentryOptions *options =
        [self getValidOptions:@{ @"swizzleClassNameExcludes" : swizzleClassNameExcludes }];

    XCTAssertEqualObjects(expected, options.swizzleClassNameExcludes);
}

- (void)testTracesSampleRate
{
    SentryOptions *options = [self getValidOptions:@{ @"tracesSampleRate" : @0.1 }];

    XCTAssertEqual(options.tracesSampleRate.doubleValue, 0.1);
}

- (void)testDefaultTracesSampleRate
{
    SentryOptions *options = [self getValidOptions:@{ }];
    XCTAssertEqual(options.tracesSampleRate.doubleValue, 0);
}

- (void)testTracesSampleRate_SetToNil
{
    SentryOptions *options = [[SentryOptions alloc] init];
    options.tracesSampleRate = nil;
    XCTAssertNil(options.tracesSampleRate);
    XCTAssertEqual(options.tracesSampleRate.doubleValue, 0);
}

- (void)testTracesSampleRateLowerBound
{
    SentryOptions *options = [[SentryOptions alloc] init];
    options.tracesSampleRate = @0.5;

    NSNumber *lowerBound = @0;
    options.tracesSampleRate = lowerBound;
    XCTAssertEqual(lowerBound, options.tracesSampleRate);

    options.tracesSampleRate = @0.5;

    NSNumber *tooLow = @-0.01;
    options.tracesSampleRate = tooLow;
    XCTAssertEqual(options.tracesSampleRate.doubleValue, 0);
}

- (void)testTracesSampleRateUpperBound
{
    SentryOptions *options = [[SentryOptions alloc] init];
    options.tracesSampleRate = @0.5;

    NSNumber *lowerBound = @1;
    options.tracesSampleRate = lowerBound;
    XCTAssertEqual(lowerBound, options.tracesSampleRate);

    options.tracesSampleRate = @0.5;

    NSNumber *tooLow = @1.01;
    options.tracesSampleRate = tooLow;
    XCTAssertEqual(options.tracesSampleRate.doubleValue, 0);
}

- (double)tracesSamplerCallback:(NSDictionary *)context
{
    return 0.1;
}

- (void)testTracesSampler
{
    SentryTracesSamplerCallback sampler = ^(SentrySamplingContext *context) {
        XCTAssertNotNil(context);
        return @1.0;
    };

    SentryOptions *options = [self getValidOptions:@{ @"tracesSampler" : sampler }];

    SentrySamplingContext *context = [[SentrySamplingContext alloc] init];
    XCTAssertEqual(options.tracesSampler(context), @1.0);
}

- (void)testDefaultTracesSampler
{
    SentryOptions *options = [self getValidOptions:@{ }];
    XCTAssertNil(options.tracesSampler);
}

- (void)testGarbageTracesSampler_ReturnsNil
{
    SentryOptions *options = [self getValidOptions:@{ @"tracesSampler" : @"fault" }];
    XCTAssertNil(options.tracesSampler);
}

- (void)testIsTracingEnabled_NothingSet_IsDisabled
{
    SentryOptions *options = [[SentryOptions alloc] init];
    XCTAssertFalse(options.isTracingEnabled);
}

- (void)testIsTracingEnabled_TracesSampleRateSetToZero_IsDisabled
{
    SentryOptions *options = [[SentryOptions alloc] init];
    options.tracesSampleRate = @0.00;
    XCTAssertFalse(options.isTracingEnabled);
}

- (void)testIsTracingEnabled_TracesSampleRateSet_IsEnabled
{
    SentryOptions *options = [[SentryOptions alloc] init];
    options.tracesSampleRate = @0.01;
    XCTAssertTrue(options.isTracingEnabled);
}

- (void)testIsTracingEnabled_TracesSamplerSet_IsEnabled
{
    SentryOptions *options = [[SentryOptions alloc] init];
    options.tracesSampler = ^(SentrySamplingContext *context) {
        XCTAssertNotNil(context);
        return @0.0;
    };
    XCTAssertTrue(options.isTracingEnabled);
}

- (void)testInAppIncludes
{
    NSArray<NSString *> *expected = @[ @"iOS-Swift", @"BusinessLogic" ];
    NSArray *inAppIncludes = @[ @"iOS-Swift", @"BusinessLogic", @1 ];
    SentryOptions *options = [self getValidOptions:@{ @"inAppIncludes" : inAppIncludes }];

    NSString *bundleExecutable = [self getBundleExecutable];
    if (nil != bundleExecutable) {
        expected = [expected arrayByAddingObject:bundleExecutable];
    }

    [self assertArrayEquals:expected actual:options.inAppIncludes];
}

- (void)testAddInAppIncludes
{
    SentryOptions *options = [self getValidOptions:@{ }];
    [options addInAppInclude:@"App"];

    NSArray<NSString *> *expected = @[ @"App" ];
    NSString *bundleExecutable = [self getBundleExecutable];
    if (nil != bundleExecutable) {
        expected = [expected arrayByAddingObject:bundleExecutable];
    }

    [self assertArrayEquals:expected actual:options.inAppIncludes];
}

- (NSString *)getBundleExecutable
{
    NSDictionary *infoDict = [[NSBundle mainBundle] infoDictionary];
    return infoDict[@"CFBundleExecutable"];
}

- (void)testDefaultInAppIncludes
{
    SentryOptions *options = [self getValidOptions:@{ }];
    XCTAssertEqualObjects([self getDefaultInAppIncludes], options.inAppIncludes);
}

- (void)testDefaultInitialScope
{
    SentryOptions *options = [self getValidOptions:@{ }];
    SentryScope *scope = [[SentryScope alloc] init];
    XCTAssertIdentical(scope, options.initialScope(scope));
}

- (void)testInitialScope
{
    __block BOOL called = false;
    SentryScope * (^initialScope)(SentryScope *) = ^SentryScope *(SentryScope *scope) {
        called = true;
        return scope;
    };
    SentryOptions *options = [self getValidOptions:@{ @"initialScope" : initialScope }];
    options.initialScope([[SentryScope alloc] init]);
    XCTAssertTrue(called);
}

- (SentryOptions *)getValidOptions:(NSDictionary<NSString *, id> *)dict
{
    NSError *error = nil;

    NSMutableDictionary<NSString *, id> *options = [[NSMutableDictionary alloc] init];
    options[@"dsn"] = @"https://username:password@sentry.io/1";

    [options addEntriesFromDictionary:dict];

    SentryOptions *sentryOptions = [[SentryOptions alloc] initWithDictionary:options
                                                            didFailWithError:&error];
    XCTAssertNil(error);
    return sentryOptions;
}

- (void)testURLSession
{
    NSURLSession *urlSession = [NSURLSession
        sessionWithConfiguration:[NSURLSessionConfiguration ephemeralSessionConfiguration]];

    SentryOptions *options = [self getValidOptions:@{ @"urlSession" : urlSession }];

    XCTAssertNotNil(options.urlSession);
}

- (void)testUrlSessionDelegate
{
    id<NSURLSessionDelegate> urlSessionDelegate = [[UrlSessionDelegateSpy alloc] init];

    SentryOptions *options = [self getValidOptions:@{ @"urlSessionDelegate" : urlSessionDelegate }];

    XCTAssertNotNil(options.urlSessionDelegate);
}

- (void)testDefaultSwiftAsyncStacktraces
{
    SentryOptions *options = [[SentryOptions alloc] init];
#if SDK_V10
    XCTAssertTrue(options.swiftAsyncStacktraces);
#else
    XCTAssertFalse(options.swiftAsyncStacktraces);
#endif // SDK_V10
}

- (void)testInitialSwiftAsyncStacktraces
{
    SentryOptions *options = [self getValidOptions:@{ }];
#if SDK_V10
    XCTAssertTrue(options.swiftAsyncStacktraces);
#else
    XCTAssertFalse(options.swiftAsyncStacktraces);
#endif // SDK_V10
}

- (void)testInitialSwiftAsyncStacktracesYes
{
    SentryOptions *options = [self getValidOptions:@{ @"swiftAsyncStacktraces" : @YES }];
    XCTAssertTrue(options.swiftAsyncStacktraces);
}

- (void)testEnableSpotlight
{
    [self testBooleanField:@"enableSpotlight" defaultValue:NO];
}

- (void)testSpotlightUrl
{
    SentryOptions *options = [self getValidOptions:@{ @"spotlightUrl" : @"http://localhost:1010" }];
    XCTAssertEqualObjects(options.spotlightUrl, @"http://localhost:1010");

    SentryOptions *options2 = [self getValidOptions:@{ @"spotlightUrl" : @"" }];
    XCTAssertEqualObjects(options2.spotlightUrl, @"");

    SentryOptions *options3 = [self getValidOptions:@{ @"spotlightUrl" : @2 }];
    XCTAssertEqualObjects(options3.spotlightUrl, @"http://localhost:8969/stream");
}

#if SENTRY_HAS_UIKIT && !SDK_V10
- (void)testIsAppHangTrackingDisabled_WhenOptionDisabled
{
    SentryOptions *options = [self getValidOptions:@{ @"enableAppHangTracking" : @NO }];
    XCTAssertTrue(options.isAppHangTrackingDisabled);
}

- (void)testIsAppHangTrackingDisabled_WhenAppHangTimeoutIntervalZero
{
    // Setting appHangTimeoutInterval to 0 is invalid and resets it to the default, so it does not
    // disable app hang tracking.
    SentryOptions *options =
        [self getValidOptions:@{ @"enableAppHangTracking" : @YES, @"appHangTimeoutInterval" : @0 }];
    XCTAssertFalse(options.isAppHangTrackingDisabled);
}
#endif // SENTRY_HAS_UIKIT && !SDK_V10

#pragma mark - Strict Trace Continuation

- (void)testStrictTraceContinuation
{
    [self testBooleanField:@"strictTraceContinuation" defaultValue:NO];
}

- (void)testOrgId_Default
{
    SentryOptions *options = [self getValidOptions:@{ }];
    XCTAssertNil(options.orgId);
}

- (void)testOrgId_SetViaDict
{
    SentryOptions *options = [self getValidOptions:@{ @"orgId" : @"12345" }];
    XCTAssertEqualObjects(options.orgId, @"12345");
}

- (void)testOrgId_InvalidType_Ignored
{
    SentryOptions *options = [self getValidOptions:@{ @"orgId" : @42 }];
    XCTAssertNil(options.orgId);
}

- (void)testEffectiveOrgId_PrefersExplicitOverDsn
{
    SentryOptions *options = [self getValidOptions:@{ @"orgId" : @"999" }];
    options.dsn = @"https://key@o123.ingest.sentry.io/456";
    XCTAssertEqualObjects(options.effectiveOrgId, @"999");
}

- (void)testEffectiveOrgId_FallsBackToDsn
{
    SentryOptions *options = [self getValidOptions:@{ }];
    options.dsn = @"https://key@o123.ingest.sentry.io/456";
    XCTAssertEqualObjects(options.effectiveOrgId, @"123");
}

- (void)testEffectiveOrgId_NilWhenNoDsnOrgId
{
    SentryOptions *options = [self getValidOptions:@{ }];
    options.dsn = @"https://key@sentry.io/456";
    XCTAssertNil(options.effectiveOrgId);
}

- (void)testEffectiveOrgId_EmptyExplicitFallsBackToDsn
{
    SentryOptions *options = [self getValidOptions:@{ @"orgId" : @"" }];
    options.dsn = @"https://key@o123.ingest.sentry.io/456";
    XCTAssertEqualObjects(options.effectiveOrgId, @"123");
}

#pragma mark - Private

- (void)assertArrayEquals:(NSArray<NSString *> *)expected actual:(NSArray<NSString *> *)actual
{
    XCTAssertEqualObjects([expected sortedArrayUsingSelector:@selector(compare:)],
        [actual sortedArrayUsingSelector:@selector(compare:)]);
}

- (void)testBooleanField:(NSString *)property
{
    [self testBooleanField:property defaultValue:YES];
}

- (void)testBooleanField:(NSString *)property defaultValue:(BOOL)defaultValue
{
    // Opposite of default
    SentryOptions *options = [self getValidOptions:@{ property : @(!defaultValue) }];
    XCTAssertEqual(!defaultValue, [self getProperty:property of:options]);

    // Default
    options = [self getValidOptions:@{ }];
    XCTAssertEqual(defaultValue, [self getProperty:property of:options]);

    // Garbage
    options = [self getValidOptions:@{ property : @"" }];
    XCTAssertEqual(NO, [self getProperty:property of:options]);
}

- (BOOL)getProperty:(NSString *)property of:(SentryOptions *)options
{
    SEL selector = NSSelectorFromString(property);
    NSAssert(
        [options respondsToSelector:selector], @"Options doesn't have a property '%@'", property);

    NSInvocation *invocation = [NSInvocation
        invocationWithMethodSignature:[[options class]
                                          instanceMethodSignatureForSelector:selector]];
    [invocation setSelector:selector];
    [invocation setTarget:options];
    [invocation invoke];
    BOOL result;
    [invocation getReturnValue:&result];

    return result;
}

- (NSArray<NSString *> *)getDefaultInAppIncludes
{
    NSDictionary *infoDict = [[NSBundle mainBundle] infoDictionary];
    NSString *bundleExecutable = infoDict[@"CFBundleExecutable"];
    NSArray<NSString *> *result;
    if (nil == bundleExecutable) {
        result = @[];
    } else {
        result = @[ bundleExecutable ];
    }
    return result;
}

@end
