#ifndef SENTRY_KSCRASH_BINARY_IMAGE_REVISION_H
#define SENTRY_KSCRASH_BINARY_IMAGE_REVISION_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Reads dyld's opaque image-list change revision with acquire semantics.
 *
 * Returns true and writes the revision into @c outRevision when dyld's
 * @c dyld_all_image_infos table is available and exposes @c infoArrayChangeTimestamp
 * (version >= 15). Returns false if unavailable, in which case callers must
 * fall back to conservative acquisition.
 */
bool sentry_dyldImageListRevision(uint64_t *outRevision);

#ifdef __cplusplus
}
#endif

#endif // SENTRY_KSCRASH_BINARY_IMAGE_REVISION_H
