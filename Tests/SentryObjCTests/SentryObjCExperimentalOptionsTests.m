@import SentryObjC;
@import XCTest;

@interface SentryObjCExperimentalOptionsTests : XCTestCase
@end

@implementation SentryObjCExperimentalOptionsTests

#pragma mark - MetricKit

- (void)testHangReportingMode_whenDefault_shouldUseLegacy
{
    // -- Arrange --
    SentryObjCOptions *options = [[SentryObjCOptions alloc] init];

    // -- Assert --
    XCTAssertEqual(options.experimental.metrickit.hangReportingMode,
        SentryObjCMetricKitHangReportingModeLegacy);
}

- (void)testHangReportingMode_whenToggled_shouldRetainMode
{
    // -- Arrange --
    SentryObjCOptions *options = [[SentryObjCOptions alloc] init];

    // -- Act --
    options.experimental.metrickit.hangReportingMode
        = SentryObjCMetricKitHangReportingModeFlamegraphAttachment;

    // -- Assert --
    XCTAssertEqual(options.experimental.metrickit.hangReportingMode,
        SentryObjCMetricKitHangReportingModeFlamegraphAttachment);

    // -- Act --
    options.experimental.metrickit.hangReportingMode = SentryObjCMetricKitHangReportingModeLegacy;

    // -- Assert --
    XCTAssertEqual(options.experimental.metrickit.hangReportingMode,
        SentryObjCMetricKitHangReportingModeLegacy);
}

#pragma mark - Init

- (void)testInit_shouldCreateInstance
{
    // -- Act --
    SentryObjCExperimentalOptions *options = [[SentryObjCExperimentalOptions alloc] init];

    // -- Assert --
    XCTAssertNotNil(options);
}

- (void)testCPPExceptionOption_whenKSCrashOnly_shouldNotExistOnExperimentalOptions
{
    // -- Arrange --
    SentryObjCExperimentalOptions *options = [[SentryObjCExperimentalOptions alloc] init];

    // -- Assert --
    XCTAssertFalse(
        [options respondsToSelector:NSSelectorFromString(@"enableUnhandledCPPExceptionsV2")]);
    XCTAssertFalse(
        [options respondsToSelector:NSSelectorFromString(@"setEnableUnhandledCPPExceptionsV2:")]);
}

#pragma mark - enableNewURLLoaderSwizzling

- (void)testEnableNewURLLoaderSwizzling_whenDefault_shouldBeFalse
{
    // -- Arrange --
    SentryObjCOptions *options = [[SentryObjCOptions alloc] init];

    // -- Assert --
    XCTAssertFalse(options.experimental.enableNewURLLoaderSwizzling);
}

- (void)testEnableNewURLLoaderSwizzling_whenToggled_shouldRetainValue
{
    // -- Arrange --
    SentryObjCOptions *options = [[SentryObjCOptions alloc] init];

    // -- Act --
    options.experimental.enableNewURLLoaderSwizzling = YES;

    // -- Assert --
    XCTAssertTrue(options.experimental.enableNewURLLoaderSwizzling);

    // -- Act --
    options.experimental.enableNewURLLoaderSwizzling = NO;

    // -- Assert --
    XCTAssertFalse(options.experimental.enableNewURLLoaderSwizzling);
}

@end
