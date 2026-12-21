#ifndef SENTRY_DYLD_SHARED_CACHE_H
#define SENTRY_DYLD_SHARED_CACHE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    uintptr_t start;
    uintptr_t length;
    bool executable;
} SentryDyldSharedCacheRange;

/**
 * Readable, non-writable regions discovered while extracting image metadata. Access only under
 * the binary image cache's acquisition lock, never from a crash handler. A full table still
 * serves hits; new regions take the normal safe-copy path.
 */
typedef struct {
    SentryDyldSharedCacheRange ranges[64];
    uintptr_t origin;
    uint32_t submapID;
    uint32_t count;
} SentryDyldSharedCache;

typedef struct {
    uint64_t vmAddress;
    uint64_t size;
    const uint8_t *uuid;
} SentryDyldSharedImage;

/** Reset the table and identify the system shared cache, or leave direct reads disabled. */
void sentry_initDyldSharedCache(SentryDyldSharedCache *cache);

/** True only if the entire NUL-terminated string fits in a verified range and within maxLength. */
bool sentry_sharedCacheContainsName(
    SentryDyldSharedCache *cache, const char *name, size_t maxLength);

/** Read __TEXT and LC_UUID only from a verified cache image. The UUID is borrowed from the cache.
 */
bool sentry_readSharedCacheImage(
    SentryDyldSharedCache *cache, const void *header, SentryDyldSharedImage *image);

#ifdef __cplusplus
}
#endif

#endif // SENTRY_DYLD_SHARED_CACHE_H
