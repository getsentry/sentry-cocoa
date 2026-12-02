@import SentryProfiling;
#import <XCTest/XCTest.h>

@interface SentryProfilingIdTests : XCTestCase
@end

@implementation SentryProfilingIdTests

- (void)testInit_whenCreatedFromUUID_shouldUseCanonicalWireFormat
{
    // -- Arrange --
    NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:@"01234567-89AB-CDEF-0123-456789ABCDEF"];

    // -- Act --
    SentryProfilingId *identifier = [[SentryProfilingId alloc] initWithUUID:uuid];

    // -- Assert --
    XCTAssertEqualObjects(identifier.stringValue, @"0123456789abcdef0123456789abcdef");
    XCTAssertEqualObjects(identifier.description, identifier.stringValue);
    XCTAssertNotEqualObjects([[SentryProfilingId alloc] init], [[SentryProfilingId alloc] init]);
}

- (void)testEquality_whenUUIDsMatch_shouldSupportDictionaryKeys
{
    // -- Arrange --
    NSUUID *uuid = [[NSUUID alloc] init];
    SentryProfilingId *first = [[SentryProfilingId alloc] initWithUUID:uuid];
    SentryProfilingId *second = [[SentryProfilingId alloc] initWithUUID:uuid];

    // -- Act --
    NSDictionary<SentryProfilingId *, NSString *> *values = @{ first : @"profile" };

    // -- Assert --
    XCTAssertNotEqual(first, second);
    XCTAssertEqualObjects(first, second);
    XCTAssertEqual(first.hash, second.hash);
    XCTAssertEqualObjects(values[second], @"profile");
    XCTAssertEqual([first copy], first);
    XCTAssertFalse([first isEqual:first.stringValue]);
}

@end
