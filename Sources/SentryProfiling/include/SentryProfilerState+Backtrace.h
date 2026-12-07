#if defined(__OBJC__) && defined(__cplusplus)

#    import "SentryProfilerState.h"
#    import "SentryProfilingBacktrace.hpp"

NS_ASSUME_NONNULL_BEGIN

typedef void (*SentryProfilingBacktraceDebugLog)(
    NSString *threadID, SentryProfilingSample *sample, NSArray<NSString *> *functionNames);

@interface SentryProfilerState ()

- (void)appendBacktrace:(const sentry::profiling::Backtrace &)backtrace
           dateProvider:(NSTimeInterval (*)(void))dateProvider
            symbolicate:(BOOL)symbolicate
               debugLog:(SentryProfilingBacktraceDebugLog _Nullable)debugLog;

@end

NS_ASSUME_NONNULL_END

#endif // defined(__OBJC__) && defined(__cplusplus)
