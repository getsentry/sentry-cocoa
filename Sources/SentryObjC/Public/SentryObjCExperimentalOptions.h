#import <Foundation/Foundation.h>
#if !__has_include(<SentryObjC/SentryObjCDefines.h>)
#    import "SentryObjCDefines.h"
#else
#    import <SentryObjC/SentryObjCDefines.h>
#endif
NS_ASSUME_NONNULL_BEGIN

/// Options for experimental features that are subject to change or may be removed in future
/// versions.
@interface SentryObjCExperimentalOptions : NSObject

/**
 * Enables swizzling for automatic network instrumentation of the new URLSession HTTP loader.
 * Requires @c enableSwizzling and an enabled network tracking feature.
 * Classic-loader instrumentation is unaffected by this option.
 *
 * @warning This is an experimental feature and is disabled by default.
 * @note Configure this option before starting the SDK. Installed swizzles remain for the process
 * lifetime, but bypass new-loader instrumentation if the SDK restarts with this option disabled.
 */
@property (nonatomic) BOOL enableNewURLLoaderSwizzling;

/// Initializes experimental options with default values.
- (instancetype)init;

@end

NS_ASSUME_NONNULL_END
