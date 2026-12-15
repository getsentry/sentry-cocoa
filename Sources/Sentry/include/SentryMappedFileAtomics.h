#ifndef SentryMappedFileAtomics_h
#define SentryMappedFileAtomics_h

#include <stdint.h>

// Aligned, lock-free counters let a reader acquire the publication word without seeing a torn
// update. Release/acquire orders memory access, not dirty-page writeback between files.
#if defined(__cplusplus)
static_assert(__atomic_always_lock_free(sizeof(uint64_t), 0), "Mapped counters must be lock-free");
#else
_Static_assert(__atomic_always_lock_free(sizeof(uint64_t), 0), "Mapped counters must be lock-free");
#endif

static inline uint64_t
sentry_mappedLoadCounter(const uint64_t *counter)
{
    return __atomic_load_n(counter, __ATOMIC_ACQUIRE);
}

static inline void
sentry_mappedStoreCounter(uint64_t *counter, uint64_t value)
{
    __atomic_store_n(counter, value, __ATOMIC_RELEASE);
}

#endif
