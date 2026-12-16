#ifndef SENTRY_KSCRASH_BINARY_IMAGE_REVISION_H
#define SENTRY_KSCRASH_BINARY_IMAGE_REVISION_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Composite dyld image-list revision read from @c dyld_all_image_infos.
 *
 * Includes @c imageCount and @c infoArrayAddress alongside @c changeTimestamp.
 * Native dyld (verified through macOS 27.2 and physical iOS 27.2.1) and earlier
 * simulators advance @c infoArrayChangeTimestamp on dlopen/dlclose (see dyld-1378:
 * https://github.com/apple-oss-distributions/dyld/blob/fd8d0c4d52320ebf64db34f3cb280310d905c5ae/dyld/ExternallyViewableState.cpp#L503-L506),
 * whereas iOS/tvOS 27 Simulator dyld_sim (source not yet published) updates
 * @c infoArrayCount without advancing @c infoArrayChangeTimestamp.
 */
typedef struct {
    uint64_t changeTimestamp;
    uint64_t infoArrayAddress;
    uint32_t imageCount;
} SentryDyldImageListRevision;

/**
 * Reads dyld's opaque image-list revision with acquire semantics.
 *
 * Returns true and writes the revision into @c outRevision when dyld's
 * @c dyld_all_image_infos table is available (version >= 15). Returns false if
 * unavailable, in which case callers must fall back to conservative acquisition.
 */
bool sentry_dyldImageListRevision(SentryDyldImageListRevision *outRevision);

#ifdef __cplusplus
}
#endif

#endif // SENTRY_KSCRASH_BINARY_IMAGE_REVISION_H
