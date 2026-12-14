#include "SentryMemory.h"

#include <limits.h>

#include "SentryCrashMemory.h"

bool
sentryMemoryIsReadable(const void *memory, size_t byteCount)
{
    if (byteCount > INT_MAX) {
        return false;
    }
    return sentrycrashmem_isMemoryReadable(memory, (int)byteCount);
}
