#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Returns the shared SwiftPM fixture bundle or, outside SwiftPM, the test class's bundle.
FOUNDATION_EXPORT NSBundle *SentryTestResourceBundle(Class testClass)
    NS_SWIFT_NAME(sentryTestResourceBundle(for:));

NS_ASSUME_NONNULL_END
