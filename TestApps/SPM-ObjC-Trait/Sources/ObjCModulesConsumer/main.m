// Built with Clang modules.
// POC(COCOA-1427) finding: before the rename this was `@import Sentry;`. After it, `Sentry` is the
// umbrella whose generated header is empty, so Swift-defined classes need `@import SentrySwift;`.
@import Foundation;
@import SentrySwift;
@import SentryHeaders;

int
main(void)
{
    @autoreleasepool {
        // SentrySDKLog comes from the Swift-generated header, SentryId from a hand-written one.
        printf("Swift-defined class via @import SentrySwift: %s\n",
            NSStringFromClass([SentrySDKLog class]).UTF8String);
        printf(
            "SentryId length: %lu\n", (unsigned long)[[SentryId alloc] init].sentryIdString.length);
        return 0;
    }
}
