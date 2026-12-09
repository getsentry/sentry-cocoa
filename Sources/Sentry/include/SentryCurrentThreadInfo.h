#import "SentryProfilingConditionals.h"

#if SENTRY_TARGET_PROFILING_SUPPORTED
#    include <stdint.h>

// Mach port name of the current thread. TransactionContext wraps this value in a
// SentryThread. The profiler matches sampled threads by this same port name.
#    ifdef __cplusplus
extern "C" {
#    endif

uint64_t sentry_currentMachThreadId(void);

#    ifdef __cplusplus
}
#    endif
#endif
