#include "SentryDyldSharedCache.h"
#include "SentryKSCrashBinaryImageRevision.h"

#include <TargetConditionals.h>
#include <mach-o/loader.h>
#include <mach/mach.h>
#include <string.h>
#include <sys/param.h>

typedef struct {
    vm_address_t start;
    vm_size_t size;
    vm_region_submap_short_info_data_64_t info;
} SentryVMRegion;

// The short flavor skips page statistics, which can cost more than copying all the images.
// https://github.com/apple-oss-distributions/xnu/blob/f6217f891ac0bb64f3d375211650a4c1ff8ca1ea/osfmk/vm/vm_map.c#L15150-L15168
// A query in a hole can return the *next* region, so check that it contains the address.
static bool
readRegion(uintptr_t address, natural_t level, SentryVMRegion *region)
{
    natural_t depth = level;
    mach_msg_type_number_t count = VM_REGION_SUBMAP_SHORT_INFO_COUNT_64;
    region->start = address;
    if (vm_region_recurse_64(mach_task_self(), &region->start, &region->size, &depth,
            (vm_region_recurse_info_t)&region->info, &count)
            != KERN_SUCCESS
        || count != VM_REGION_SUBMAP_SHORT_INFO_COUNT_64 || depth != level) {
        return false;
    }

    const vm_region_submap_short_info_data_64_t *info = &region->info;
    const bool expectedRegionType = (info->is_submap != 0) == (level == 0);
    const bool containsAddress = region->start <= address && address - region->start < region->size;
    const bool endFits = region->size <= UINTPTR_MAX - region->start;
    const bool readable = (info->protection & VM_PROT_READ) != 0;
    const bool disallowsWrite = ((info->protection | info->max_protection) & VM_PROT_WRITE) == 0;

    return expectedRegionType && containsAddress && endFits && readable && disallowsWrite;
}

void
sentry_initDyldSharedCache(SentryDyldSharedCache *cache)
{
    cache->count = 0;
    cache->submapID = 0;

    // Simulator caches can be privately mapped. Only use the native 64-bit ARM layout.
#if defined(__arm64__) && defined(__LP64__) && !TARGET_OS_SIMULATOR
    uintptr_t base = sentry_dyldSharedCacheBaseAddress();
    SentryVMRegion region;
    if (base != 0 && readRegion(base, 0, &region) && region.info.offset <= region.start) {
        cache->origin = region.start - region.info.offset;
        cache->submapID = region.info.object_id;
    }
#endif
}

// We can reuse these ranges across dlclose because dyld excludes shared-cache images from
// the list of unload candidates in RuntimeState::garbageCollectInner:
// https://github.com/apple-oss-distributions/dyld/blob/fd8d0c4d52320ebf64db34f3cb280310d905c5ae/dyld/DyldRuntimeState.cpp#L1588-L1605
// This relies on normal loader behavior, not on VM permissions guaranteeing lifetime. XNU
// deliberately leaves executable mappings replaceable, e.g. for code interposition:
// https://github.com/apple-oss-distributions/xnu/blob/f6217f891ac0bb64f3d375211650a4c1ff8ca1ea/osfmk/vm/vm_shared_region.c#L1257-L1286
static const SentryDyldSharedCacheRange *
findRange(SentryDyldSharedCache *cache, uintptr_t address)
{
    if (cache->submapID == 0 || address < cache->origin) {
        return NULL;
    }

    for (uint32_t i = 0; i < cache->count; i++) {
        const SentryDyldSharedCacheRange *range = &cache->ranges[i];
        // Unsigned subtraction places addresses below start outside this non-wrapping range.
        if (address - range->start < range->length) {
            return range;
        }
    }

    if (cache->count >= sizeof(cache->ranges) / sizeof(cache->ranges[0])) {
        return NULL;
    }

    // XNU reports the submap's object_id as a 32-bit hash, not a unique handle:
    // https://github.com/apple-oss-distributions/xnu/blob/f6217f891ac0bb64f3d375211650a4c1ff8ca1ea/osfmk/vm/vm_map.c#L15508-L15519
    // https://github.com/apple-oss-distributions/xnu/blob/f6217f891ac0bb64f3d375211650a4c1ff8ca1ea/osfmk/vm/vm_object_internal.h#L776
    // Also require the same origin as dyld's base. XNU advances the address and submap offset
    // together when it splits the shared region across multiple entries:
    // https://github.com/apple-oss-distributions/xnu/blob/f6217f891ac0bb64f3d375211650a4c1ff8ca1ea/osfmk/vm/vm_shared_region.c#L2445-L2493
    SentryVMRegion parent;
    if (!readRegion(address, 0, &parent)) {
        return NULL;
    }

    const bool sameSubmap = parent.info.object_id == cache->submapID;
    const bool sameOrigin
        = parent.start >= cache->origin && parent.start - cache->origin == parent.info.offset;
    SentryVMRegion leaf;
    if (!(sameSubmap && sameOrigin && readRegion(address, 1, &leaf))) {
        return NULL;
    }

    // Trust only the intersection of the matching submap and the actual readable mapping.
    const uintptr_t start = MAX(parent.start, leaf.start);
    const uintptr_t end = MIN(parent.start + parent.size, leaf.start + leaf.size);
    SentryDyldSharedCacheRange *range = &cache->ranges[cache->count++];
    range->start = start;
    range->length = end - start;
    range->executable = (leaf.info.protection & VM_PROT_EXECUTE) != 0;

    return range;
}

bool
sentry_sharedCacheContainsName(SentryDyldSharedCache *cache, const char *name, size_t maxLength)
{
    const SentryDyldSharedCacheRange *range = findRange(cache, (uintptr_t)name);
    if (range == NULL) {
        return false;
    }

    const size_t available = range->length - ((uintptr_t)name - range->start);
    const size_t searchLength = MIN(available, maxLength);
    const char *const terminator = memchr(name, '\0', searchLength);

    return terminator != NULL;
}

bool
sentry_readSharedCacheImage(
    SentryDyldSharedCache *cache, const void *header, SentryDyldSharedImage *image)
{
    uintptr_t address = (uintptr_t)header;
    const SentryDyldSharedCacheRange *range = findRange(cache, address);
    if (range == NULL || !range->executable || address % 8 != 0) {
        return false;
    }

    const struct mach_header_64 *mh = header;
    const size_t available = range->length - (address - range->start);
    if (available < sizeof(*mh)) {
        return false;
    }

    const uint32_t maxLoadCommandSize = 1u << 20; // Match ksbic_copyTaskImage's 1 MiB limit.
    const bool is64Bit = mh->magic == MH_MAGIC_64;
    const bool inSharedCache = (mh->flags & MH_DYLIB_IN_CACHE) != 0;
    const bool commandsFit = mh->sizeofcmds <= available - sizeof(*mh);
    const bool reasonableSize = mh->sizeofcmds <= maxLoadCommandSize;
    if (!(is64Bit && inSharedCache && commandsFit && reasonableSize)) {
        return false;
    }

    // ksdl_binaryImageForHeader also follows pointers outside the load commands for crash info,
    // which this range check does not cover.
    SentryDyldSharedImage result = { 0 };
    const uint8_t *cursor = (const uint8_t *)(mh + 1);
    size_t remaining = mh->sizeofcmds;
    for (uint32_t i = 0; i < mh->ncmds; i++) {
        const struct load_command *command = (const struct load_command *)cursor;
        if (remaining < sizeof(*command)) {
            return false;
        }

        const bool validSize
            = command->cmdsize >= sizeof(*command) && command->cmdsize <= remaining;
        const bool aligned = command->cmdsize % 8 == 0;
        if (!(validSize && aligned)) {
            return false;
        }

        if (command->cmd == LC_SEGMENT_64) {
            const struct segment_command_64 *segment = (const struct segment_command_64 *)cursor;
            if (command->cmdsize < sizeof(*segment)) {
                return false;
            }

            if (strncmp(segment->segname, SEG_TEXT, sizeof(segment->segname)) == 0) {
                result.vmAddress = segment->vmaddr;
                result.size = segment->vmsize;
            }
        } else if (command->cmd == LC_UUID) {
            if (command->cmdsize < sizeof(struct uuid_command)) {
                return false;
            }

            result.uuid = ((const struct uuid_command *)cursor)->uuid;
        }

        cursor += command->cmdsize;
        remaining -= command->cmdsize;
    }

    if (remaining != 0 || result.size == 0) {
        return false;
    }

    *image = result;

    return true;
}
