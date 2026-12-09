// Exercise Darwin's assertion handler even when the test app is built with NDEBUG.
#undef NDEBUG
#include <assert.h>

void
CrashE2ETriggerCAssertion(void)
{
    assert(0 && "CrashE2E: C inventory invariant violated");
}
