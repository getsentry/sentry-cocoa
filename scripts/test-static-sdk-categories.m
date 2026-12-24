#import <Foundation/Foundation.h>
@import Sentry;

// Link each model on its own, without referencing SentrySDK.
int
main(void)
{
    @autoreleasepool {
#if defined(TEST_EXCEPTION)
        SentryException *exception = [[SentryException alloc] initWithValue:@"test" type:@"Error"];
        exception.mechanism = [[SentryMechanism alloc] initWithType:@"example"];
        exception.stacktrace = [[SentryStacktrace alloc] initWithFrames:@[]
                                                              registers:@ { @"pc" : @"0x1234" }];
        NSDictionary *serialized = exception.serialize;
        if (![serialized[@"mechanism"][@"type"] isEqual:@"example"]
            || ![serialized[@"stacktrace"][@"registers"][@"pc"] isEqual:@"0x1234"]) {
            NSLog(@"Expected mechanism and stacktrace in serialized exception: %@", serialized);
            return EXIT_FAILURE;
        }
#elif defined(TEST_MESSAGE)
        SentryMessage *message = [[SentryMessage alloc] initWithFormatted:@"hello"];
        NSString *expected = [NSString
            stringWithFormat:@"<SentryMessage: %p, %@>", message, @ { @"formatted" : @"hello" }];
        if (![message.description isEqualToString:expected]) {
            NSLog(@"Expected %@, got %@", expected, message.description);
            return EXIT_FAILURE;
        }
#else
#    error Select TEST_EXCEPTION or TEST_MESSAGE
#endif
    }
    return EXIT_SUCCESS;
}
