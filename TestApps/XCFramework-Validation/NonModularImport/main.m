#import <AppKit/AppKit.h>
#import <Sentry/Sentry-Swift.h>

int
main(void)
{
    @autoreleasepool {
        return [SentrySDKLog class] != Nil && SentryVersionNumber > 0 && SentryVersionString[0] != 0
            ? EXIT_SUCCESS
            : EXIT_FAILURE;
    }
}
