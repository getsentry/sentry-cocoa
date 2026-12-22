#import <Foundation/Foundation.h>
@import Sentry;

// Compile twice. Neither model should rely on the other (or SentrySDK) to
// pull in Objective-C categories from SentryClient.o.
int
main(void)
{
    @autoreleasepool {
#if TEST_EXCEPTION
        SentryException *exception = [[SentryException alloc] initWithValue:@"test" type:@"Error"];
        exception.mechanism = [[SentryMechanism alloc] initWithType:@"example"];
        exception.stacktrace = [[SentryStacktrace alloc] initWithFrames:@[]
                                                              registers:@ { @"pc" : @"0x1234" }];
        NSDictionary *serialized = exception.serialize;
        if (![serialized[@"mechanism"][@"type"] isEqual:@"example"]) {
            fprintf(stderr, "SentryException.serialize dropped the mechanism\n");
            return EXIT_FAILURE;
        }
        if (![serialized[@"stacktrace"][@"registers"][@"pc"] isEqual:@"0x1234"]) {
            fprintf(stderr, "SentryException.serialize dropped the stacktrace\n");
            return EXIT_FAILURE;
        }
#else
        SentryMessage *message = [[SentryMessage alloc] initWithFormatted:@"hello"];
        NSString *expected = [NSString
            stringWithFormat:@"<SentryMessage: %p, %@>", message, @ { @"formatted" : @"hello" }];
        if (![message.description isEqualToString:expected]) {
            fprintf(stderr, "SentryMessage.description omitted the serialized message\n");
            return EXIT_FAILURE;
        }
#endif
    }
    return EXIT_SUCCESS;
}
