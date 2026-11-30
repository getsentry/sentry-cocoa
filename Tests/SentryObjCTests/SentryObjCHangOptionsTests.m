@import SentryObjC;
@import XCTest;

@interface SentryObjCHangOptionsTests : XCTestCase
@end

@implementation SentryObjCHangOptionsTests

- (void)testDuration_whenConfiguredWithComponents_shouldPreserveAttosecondPrecision
{
    // -- Arrange --
    SentryObjCOptions *options = [[SentryObjCOptions alloc] init];
    SentryObjCDuration *duration = [[SentryObjCDuration alloc] initWithSecondsComponent:1
                                                                   attosecondsComponent:-1];

    // -- Act --
    options.experimental.hangs.reportingThreshold = duration;

    // -- Assert --
    XCTAssertEqual(options.experimental.hangs.reportingThreshold.secondsComponent, 0);
    XCTAssertEqual(
        options.experimental.hangs.reportingThreshold.attosecondsComponent, 999999999999999999LL);
}

- (void)testHangs_whenDefault_shouldExposeTimingDefaults
{
    // -- Arrange --
    SentryObjCOptions *options = [[SentryObjCOptions alloc] init];

    // -- Assert --
#if !SDK_V10
    XCTAssertFalse(options.experimental.hangs.enableV3);
#endif
    XCTAssertEqual(options.experimental.hangs.profilingThreshold.timeInterval, 0.25);
    XCTAssertEqual(options.experimental.hangs.profilingSampleInterval.timeInterval, 0.05);
    XCTAssertEqual(options.experimental.hangs.reportingThreshold.timeInterval, 1);
    XCTAssertEqual(options.experimental.hangs.profilingMaxDuration.timeInterval, 10);
    XCTAssertNil(options.experimental.hangs.beforeSendHang);
}

- (void)testHangs_whenNonPositiveTimingsConfigured_shouldNormalizeOrRestoreDefaults
{
    for (NSNumber *value in @[ @0, @-1 ]) {
        // -- Arrange --
        SentryObjCOptions *options = [[SentryObjCOptions alloc] init];
        SentryObjCDuration *duration = [SentryObjCDuration seconds:value.doubleValue];

        // -- Act --
        options.experimental.hangs.profilingThreshold = duration;
        options.experimental.hangs.profilingSampleInterval = duration;
        options.experimental.hangs.reportingThreshold = duration;
        options.experimental.hangs.profilingMaxDuration = duration;

        // -- Assert --
        XCTAssertEqual(options.experimental.hangs.profilingThreshold.timeInterval, 0);
        XCTAssertEqual(options.experimental.hangs.profilingSampleInterval.timeInterval, 0.05);
        XCTAssertEqual(options.experimental.hangs.reportingThreshold.timeInterval, 0);
        XCTAssertEqual(options.experimental.hangs.profilingMaxDuration.timeInterval, 10);
    }
}

- (void)testHangs_whenConfigured_shouldPreserveValuesAcrossAccessors
{
    // -- Arrange --
    SentryObjCOptions *options = [[SentryObjCOptions alloc] init];
    SentryObjCHangOptions *hangs = options.experimental.hangs;

    // -- Act --
    hangs.profilingThreshold = [SentryObjCDuration milliseconds:375];
    hangs.profilingSampleInterval = [SentryObjCDuration milliseconds:12.5];
    hangs.reportingThreshold = [SentryObjCDuration seconds:2.5];
    hangs.profilingMaxDuration = [SentryObjCDuration seconds:15];
#if !SDK_V10
    hangs.enableV3 = YES;
#endif

    // -- Assert --
    XCTAssertEqual(options.experimental.hangs.profilingThreshold.timeInterval, 0.375);
    XCTAssertEqual(options.experimental.hangs.profilingSampleInterval.timeInterval, 0.0125);
    XCTAssertEqual(options.experimental.hangs.reportingThreshold.timeInterval, 2.5);
    XCTAssertEqual(options.experimental.hangs.profilingMaxDuration.timeInterval, 15);
#if !SDK_V10
    XCTAssertTrue(options.experimental.hangs.enableV3);
#endif
}

- (void)testBeforeSendHang_whenConfigured_shouldExposeEventAndAttachments
{
    // -- Arrange --
    SentryObjCOptions *options = [[SentryObjCOptions alloc] init];
    SentryObjCEvent *event = [[SentryObjCEvent alloc] initWithLevel:SentryObjCLevelError];
    SentryObjCHint *hint = [[SentryObjCHint alloc] init];
    hint.attachments = @[ [[SentryObjCAttachment alloc] initWithData:[NSData data]
                                                            filename:@"hang.json"] ];
    options.experimental.hangs.beforeSendHang
        = ^SentryObjCEvent *(SentryObjCEvent *receivedEvent, SentryObjCHint *receivedHint) {
              XCTAssertEqualObjects(receivedHint.attachments.firstObject.filename, @"hang.json");
              receivedEvent.environment = @"edited";
              receivedHint.attachments = @[];
              return receivedEvent;
          };

    // -- Act --
    SentryObjCEvent *result = options.experimental.hangs.beforeSendHang(event, hint);

    // -- Assert --
    XCTAssertEqualObjects(result.environment, @"edited");
    XCTAssertEqual(hint.attachments.count, 0);
}

- (void)testBeforeSendHang_whenReturningNil_shouldAllowDroppingEvents
{
    // -- Arrange --
    SentryObjCOptions *options = [[SentryObjCOptions alloc] init];
    options.experimental.hangs.beforeSendHang
        = ^SentryObjCEvent *(SentryObjCEvent *event, SentryObjCHint *hint) { return nil; };

    // -- Act --
    SentryObjCEvent *result = options.experimental.hangs.beforeSendHang(
        [[SentryObjCEvent alloc] initWithLevel:SentryObjCLevelError],
        [[SentryObjCHint alloc] init]);
    options.experimental.hangs.beforeSendHang = nil;

    // -- Assert --
    XCTAssertNil(result);
    XCTAssertNil(options.experimental.hangs.beforeSendHang);
}

@end
