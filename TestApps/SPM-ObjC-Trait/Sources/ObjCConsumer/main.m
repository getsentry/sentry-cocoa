#import <Foundation/Foundation.h>

// Built with -fno-modules: no @import, no -Swift.h.
#if __has_include("SentryObjC.h")
#    import "SentryObjC.h"
#    define POC_HAS_SENTRY_OBJC 1
#else
#    define POC_HAS_SENTRY_OBJC 0
#endif

int
main(void)
{
    @autoreleasepool {
        printf("SentryObjC headers visible: %d\n", POC_HAS_SENTRY_OBJC);
#if POC_USE_OBJC
        printf("ObjC wrapper enabled: %d\n", SentryObjCSDK.isEnabled);
#endif
        return 0;
    }
}
