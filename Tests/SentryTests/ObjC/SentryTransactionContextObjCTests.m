#import "SentryInternalSerializable.h"
#import "SentrySpanId.h"
#import "SentrySwift.h"
#import "SentryTracer.h"
#import <XCTest/XCTest.h>

@interface SentryTransactionContextObjCTests : XCTestCase
@end

@implementation SentryTransactionContextObjCTests

- (void)testSerialize_whenInitializedWithoutName_shouldEncodeEmptyTransactionName
{
    SentryId *trace = [[SentryId alloc] init];
    SentrySpanId *span = [[SentrySpanId alloc] init];
    SentrySpanId *parent = [[SentrySpanId alloc] init];
    NSArray<SentryTransactionContext *> *contexts = @[
        [[SentryTransactionContext alloc] initWithOperation:@"op"],
        [[SentryTransactionContext alloc] initWithOperation:@"op" sampled:kSentrySampleDecisionYes],
        [[SentryTransactionContext alloc] initWithTraceId:trace
                                                   spanId:span
                                                 parentId:parent
                                                operation:@"op"
                                                  sampled:kSentrySampleDecisionNo],
        [[SentryTransactionContext alloc] initWithTraceId:trace
                                                   spanId:span
                                                 parentId:parent
                                                operation:@"op"
                                          spanDescription:@"description"
                                                  sampled:kSentrySampleDecisionYes],
        [[SentryTransactionContext alloc] initWithName:@"named" operation:@"op"]
    ];
    XCTAssertNotNil(contexts[0].traceId);
    XCTAssertNotNil(contexts[0].spanId);
    XCTAssertNil(contexts[0].parentSpanId);
    XCTAssertEqual(contexts[0].sampled, kSentrySampleDecisionUndecided);
    XCTAssertEqual(contexts[1].sampled, kSentrySampleDecisionYes);
    for (SentryTransactionContext *context in @[ contexts[2], contexts[3] ]) {
        XCTAssertEqualObjects(context.traceId, trace);
        XCTAssertEqualObjects(context.spanId, span);
        XCTAssertEqualObjects(context.parentSpanId, parent);
    }
    XCTAssertNil(contexts[2].spanDescription);
    XCTAssertEqual(contexts[2].sampled, kSentrySampleDecisionNo);
    XCTAssertEqualObjects(contexts[3].spanDescription, @"description");
    XCTAssertEqual(contexts[3].sampled, kSentrySampleDecisionYes);

    for (SentryTransactionContext *context in contexts) {
        XCTAssertEqual(context.nameSource, kSentryTransactionNameSourceCustom);
        SentryTracer *tracer = [[SentryTracer alloc] initWithTransactionContext:context hub:nil];
        SentryTransaction *transaction = [[SentryTransaction alloc] initWithTrace:tracer
                                                                         children:@[]];
        NSData *data = [NSJSONSerialization dataWithJSONObject:[transaction serialize]
                                                       options:0
                                                         error:NULL];
        NSDictionary *decoded = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
        XCTAssertEqualObjects(
            decoded[@"transaction"], context == contexts.lastObject ? @"named" : @"");
    }
}

@end
