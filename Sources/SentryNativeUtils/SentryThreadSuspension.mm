#include "SentryThreadSuspension.h"

#include <atomic>

// A lock-free flag lets contenders yield without waiting on an owner that may suspend them.
static std::atomic_flag g_threadSuspensionAdmission = ATOMIC_FLAG_INIT;

bool
sentryThreadSuspensionTryAcquire(void)
{
    return !g_threadSuspensionAdmission.test_and_set(std::memory_order_acquire);
}

void
sentryThreadSuspensionRelease(void)
{
    g_threadSuspensionAdmission.clear(std::memory_order_release);
}
