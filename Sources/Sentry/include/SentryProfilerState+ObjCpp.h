#import "SentryProfilingConditionals.h"

#if SENTRY_TARGET_PROFILING_SUPPORTED

#    import "SentryProfilerState.h"
#    import "SentryProfilingBacktrace.hpp"

void sentry_appendSDKProfilerBacktrace(
    SentryProfilerState *state, const sentry::profiling::Backtrace &backtrace);

#endif // SENTRY_TARGET_PROFILING_SUPPORTED
