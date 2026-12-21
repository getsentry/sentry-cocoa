#include "SentryKSCrashBinaryImageRevision.h"

#include <mach/mach.h>
#include <stdatomic.h>
#include <stddef.h>

// Cached process-lifetime pointer from idempotent TASK_DYLD_INFO.
// Atomic for lock-free fast-path reads.
static _Atomic(const struct dyld_all_image_infos *) g_dyldAllImageInfos = NULL;

static const struct dyld_all_image_infos *
sentry_getDyldAllImageInfos(void)
{
    const struct dyld_all_image_infos *cached
        = atomic_load_explicit(&g_dyldAllImageInfos, memory_order_acquire);
    if (cached != NULL) {
        return cached;
    }

    struct task_dyld_info dyldInfo;
    mach_msg_type_number_t count = TASK_DYLD_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_DYLD_INFO, (task_info_t)&dyldInfo, &count)
        != KERN_SUCCESS) {
        return NULL;
    }

    const struct dyld_all_image_infos *infos
        = (const struct dyld_all_image_infos *)(uintptr_t)dyldInfo.all_image_info_addr;
    if (infos == NULL) {
        return NULL;
    }

    atomic_store_explicit(&g_dyldAllImageInfos, infos, memory_order_release);
    return infos;
}

bool
sentry_dyldImageListRevision(SentryDyldImageListRevision *outRevision)
{
    if (outRevision == NULL) {
        return false;
    }

    const struct dyld_all_image_infos *infos = sentry_getDyldAllImageInfos();
    if (infos == NULL || infos->version < 15) {
        return false;
    }

    outRevision->changeTimestamp
        = __atomic_load_n(&infos->infoArrayChangeTimestamp, __ATOMIC_ACQUIRE);
    outRevision->infoArrayAddress
        = (uint64_t)(uintptr_t)__atomic_load_n(&infos->infoArray, __ATOMIC_ACQUIRE);
    outRevision->imageCount = __atomic_load_n(&infos->infoArrayCount, __ATOMIC_ACQUIRE);
    return true;
}

uintptr_t
sentry_dyldSharedCacheBaseAddress(void)
{
    const struct dyld_all_image_infos *infos = sentry_getDyldAllImageInfos();
    // dyld sets processDetachedFromSharedRegion when it maps a private copy of the cache:
    // https://github.com/apple-oss-distributions/dyld/blob/fd8d0c4d52320ebf64db34f3cb280310d905c5ae/dyld/ExternallyViewableState.cpp#L258-L265
    if (infos == NULL || infos->version < 15 || infos->processDetachedFromSharedRegion) {
        return 0;
    }
    return infos->sharedCacheBaseAddress;
}

const struct dyld_uuid_info *
sentry_dyldImageUUIDs(uintptr_t *count)
{
    const struct dyld_all_image_infos *infos = sentry_getDyldAllImageInfos();
    if (infos == NULL || infos->version < 8 || count == NULL) {
        return NULL;
    }

    // dyld clears uuidArray during updates and publishes it again after updating the count.
    const struct dyld_uuid_info *entries = __atomic_load_n(&infos->uuidArray, __ATOMIC_ACQUIRE);
    *count = __atomic_load_n(&infos->uuidArrayCount, __ATOMIC_ACQUIRE);
    return entries;
}
