#import <XCTest/XCTest.h>
#if SWIFT_PACKAGE
#    import "SentryId.h"
#    import "SentrySwift.h"
#else
@import Sentry;
#endif

@interface SentryBaggageObjCTests : XCTestCase

@end

@implementation SentryBaggageObjCTests

- (void)testInit_whenSerializingOriginalBaggage_shouldPreserveOnlyNonReservedValues
{
    // -- Arrange --
    SentryBaggage *baggage = [[SentryBaggage alloc] init];

    // -- Act --
    NSString *header = [baggage toHTTPHeaderWithOriginalBaggage:@{
        @"other" : @"value",
        @"sentry-public_key" : @"original key",
        @"sentry-trace_id" : @"original trace",
    }];

    // -- Assert --
    XCTAssertEqualObjects(header, @"other=value");
    XCTAssertEqualObjects(baggage.traceId, SentryId.empty);
    XCTAssertEqualObjects(baggage.publicKey, @"");
}

- (void)testInitializers_whenCreatedWithValues_shouldExposeProperties
{
    // -- Arrange --
    SentryId *traceId = SentryId.empty;

    // -- Act --
    SentryBaggage *withoutSampleRand = [[SentryBaggage alloc] initWithTraceId:traceId
                                                                    publicKey:@"public-key"
                                                                  releaseName:@"release"
                                                                  environment:@"environment"
                                                                  transaction:@"transaction"
                                                                   sampleRate:@"0.5"
                                                                      sampled:@"true"
                                                                     replayId:@"replay"];
    SentryBaggage *withSampleRand = [[SentryBaggage alloc] initWithTraceId:traceId
                                                                 publicKey:@"public-key"
                                                               releaseName:nil
                                                               environment:nil
                                                               transaction:nil
                                                                sampleRate:nil
                                                                sampleRand:@"0.25"
                                                                   sampled:nil
                                                                  replayId:nil];
    SentryBaggage *withOrgId = [[SentryBaggage alloc] initWithTraceId:traceId
                                                            publicKey:@"public-key"
                                                          releaseName:nil
                                                          environment:nil
                                                          transaction:nil
                                                           sampleRate:nil
                                                           sampleRand:nil
                                                              sampled:nil
                                                             replayId:nil
                                                                orgId:@"42"];

    // -- Assert --
    XCTAssertEqualObjects(withoutSampleRand.traceId, traceId);
    XCTAssertEqualObjects(withoutSampleRand.publicKey, @"public-key");
    XCTAssertEqualObjects(withoutSampleRand.releaseName, @"release");
    XCTAssertEqualObjects(withoutSampleRand.environment, @"environment");
    XCTAssertEqualObjects(withoutSampleRand.transaction, @"transaction");
    XCTAssertEqualObjects(withoutSampleRand.sampleRate, @"0.5");
    XCTAssertNil(withoutSampleRand.sampleRand);
    XCTAssertEqualObjects(withoutSampleRand.sampled, @"true");
    XCTAssertEqualObjects(withoutSampleRand.replayId, @"replay");
    XCTAssertNil(withoutSampleRand.orgId);
    XCTAssertNil(withoutSampleRand.userId);
    XCTAssertEqualObjects(withSampleRand.sampleRand, @"0.25");
    XCTAssertEqualObjects(withOrgId.orgId, @"42");
}

- (void)testMutableProperties_whenUpdated_shouldUpdateHeader
{
    // -- Arrange --
    SentryBaggage *baggage = [[SentryBaggage alloc] initWithTraceId:SentryId.empty
                                                          publicKey:@"public-key"
                                                        releaseName:nil
                                                        environment:nil
                                                        transaction:nil
                                                         sampleRate:nil
                                                            sampled:nil
                                                           replayId:nil];

    // -- Act --
    baggage.sampled = @"false";
    baggage.replayId = @"replay";

    // -- Assert --
    XCTAssertEqualObjects([baggage toHTTPHeaderWithOriginalBaggage:nil],
        @"sentry-public_key=public-key,sentry-replay_id=replay,sentry-sampled=false,"
        @"sentry-trace_id=00000000000000000000000000000000");
}

@end
