#import "SentryBreadcrumb+Private.h"
#import "SentryBreadcrumb.h"
#import "SentryClient.h"
#import "SentryDateUtils.h"
#import "SentryHub.h"
#import "SentryOptions+Tests.h"
#import "SentrySDK+Private.h"
#import <XCTest/XCTest.h>
#if SWIFT_PACKAGE
#    import "SentrySwift.h"
#else
@import Sentry;
#endif

@interface SentryTests : XCTestCase

@end

@implementation SentryTests

- (void)setUp
{
    [SentrySDKInternal.currentHub bindClient:nil];
}

- (void)testSharedClient
{
    NSError *error = nil;
    SentryOptions *options = [[SentryOptions alloc]
        initWithDictionary:@{ @"dsn" : @"https://username:password@app.getsentry.com/12345" }
          didFailWithError:&error];

    SentryClientInternal *client = [[SentryClientInternal alloc] initWithOptions:options];
    XCTAssertNil(error);
    XCTAssertNil([SentrySDKInternal.currentHub getClient]);
    [SentrySDKInternal.currentHub bindClient:client];
    XCTAssertNotNil([SentrySDKInternal.currentHub getClient]);
    [SentrySDKInternal.currentHub bindClient:nil];
}

- (void)testMessage
{
    SentryMessage *message = [[SentryMessage alloc] initWithFormatted:@"formatted message"];
    XCTAssertEqualObjects(message.formatted, @"formatted message");
    XCTAssertNil(message.message);
    XCTAssertNil(message.params);

    message.message = @"raw %s";
    message.params = @[ @"one" ];
    XCTAssertEqualObjects(message.message, @"raw %s");
    XCTAssertEqualObjects(message.params, (@[ @"one" ]));

    NSDictionary *serialized = [message serialize];
    XCTAssertEqualObjects(serialized[@"formatted"], @"formatted message");
    XCTAssertEqualObjects(serialized[@"message"], @"raw %s");
    XCTAssertEqualObjects(serialized[@"params"], (@[ @"one" ]));

    message.message = nil;
    message.params = nil;
    XCTAssertNil(message.message);
    XCTAssertNil(message.params);
}

- (void)testLevelOrder
{
    XCTAssertGreaterThan(kSentryLevelFatal, kSentryLevelError);
    XCTAssertGreaterThan(kSentryLevelError, kSentryLevelWarning);
    XCTAssertGreaterThan(kSentryLevelWarning, kSentryLevelInfo);
    XCTAssertGreaterThan(kSentryLevelInfo, kSentryLevelDebug);
    XCTAssertGreaterThan(kSentryLevelDebug, kSentryLevelNone);
}

- (void)testDateCategory
{
    NSTimeInterval timeInterval = 1605888590.123;
    NSDate *date = [NSDate dateWithTimeIntervalSince1970:timeInterval];
    XCTAssertEqual([sentry_fromIso8601String(sentry_toIso8601String(date)) timeIntervalSince1970],
        timeInterval);
}

- (void)testDateCategoryPrecision
{
    NSDate *date1 = [NSDate dateWithTimeIntervalSinceReferenceDate:0.1234];
    XCTAssertEqualObjects(sentry_toIso8601String(date1), @"2001-01-01T00:00:00.123Z");

    NSDate *date2 = [NSDate dateWithTimeIntervalSinceReferenceDate:0.9995];
    XCTAssertEqualObjects(sentry_toIso8601String(date2), @"2001-01-01T00:00:01.000Z");
}

- (void)testDateCategoryCompactibility
{
    NSDate *date = sentry_fromIso8601String(@"2020-02-27T11:35:26Z");
    XCTAssertEqual([date timeIntervalSince1970], 1582803326.0);
}

- (void)testToIso8601StringNil_ReturnsNil
{
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wnonnull"
    NSString *dateAsString = sentry_toIso8601String(nil);
#pragma clang diagnostic pop
    XCTAssertNil(dateAsString);
}

@end
