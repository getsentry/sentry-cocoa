#ifndef SENTRY_KSCRASH_BINARY_IMAGE_REVISION_H
#define SENTRY_KSCRASH_BINARY_IMAGE_REVISION_H

#include <mach-o/dyld_images.h>
#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Composite dyld image-list revision read from @c dyld_all_image_infos.
 *
 * Includes @c imageCount and @c infoArrayAddress alongside @c changeTimestamp.
 * Native dyld (verified on macOS 27.2 and physical iOS 27.2.1) advances
 * @c infoArrayChangeTimestamp on dlopen/dlclose (see dyld-1378:
 * https://github.com/apple-oss-distributions/dyld/blob/fd8d0c4d52320ebf64db34f3cb280310d905c5ae/dyld/ExternallyViewableState.cpp#L503-L506),
 * whereas some simulators (including iOS and visionOS 26.5 and 27.0) update
 * @c infoArrayCount without advancing @c infoArrayChangeTimestamp. A same-count
 * replacement between reads can therefore go unnoticed on these simulators.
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

/** Returns zero if dyld has no system shared cache or has mapped a private copy. */
uintptr_t sentry_dyldSharedCacheBaseAddress(void);

/**
 * Returns dyld's borrowed UUID list for images outside the shared cache, or NULL if unavailable.
 * The pointer can become invalid immediately. Copy through a safe VM read before inspecting
 * entries.
 */
const struct dyld_uuid_info *sentry_dyldImageUUIDs(uintptr_t *count);

#ifdef __cplusplus
}
#endif

#endif // SENTRY_KSCRASH_BINARY_IMAGE_REVISION_H
