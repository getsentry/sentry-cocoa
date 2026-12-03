#include "SentryMemory.h"

#include <limits.h>

// Xcode links RecordingCore through the final SDK rather than nesting it in the profiling archive.
// SwiftPM also checks this declaration against the pinned KSCrash header.
extern bool ksmem_isMemoryReadable(const void *memory, int byteCount);
#if defined(SWIFT_PACKAGE)
#    include <KSMemory.h>
#endif

bool
sentryMemoryIsReadable(const void *memory, size_t byteCount)
{
    if (byteCount > INT_MAX) {
        return false;
    }
    return ksmem_isMemoryReadable(memory, (int)byteCount);
}
