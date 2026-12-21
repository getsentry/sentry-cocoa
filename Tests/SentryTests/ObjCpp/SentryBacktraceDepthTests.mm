#import "SentryProfilingConditionals.h"

#if SENTRY_TARGET_PROFILING_SUPPORTED && !__has_feature(thread_sanitizer)

#    import "SentryBacktrace.hpp"
#    import "SentryCompiler.h"
#    import "SentrySamplingProfiler.hpp"
#    import <XCTest/XCTest.h>
#    include <atomic>
#    include <thread>

using namespace sentry::profiling;

namespace {
// Keep recursive frames visible even when the tests are optimized.
NOT_TAIL_CALLED NEVER_INLINE void
waitAtDepth(unsigned depth, dispatch_semaphore_t ready, const std::atomic_bool &stop)
{
    if (depth > 0) {
        waitAtDepth(depth - 1, ready, stop);
        return;
    }
    dispatch_semaphore_signal(ready);
    // Sleeping threads are sampled as idle.
    while (!stop.load(std::memory_order_relaxed)) { }
}
}

@interface SentryBacktraceDepthTests : XCTestCase
@end

@implementation SentryBacktraceDepthTests

- (void)testSampling_whenStackExceedsLimit_shouldKeepLeafFramesOnlyInFlutterMode
{
    // -- Arrange --
    std::atomic_bool stop { false };
    auto ready = dispatch_semaphore_create(0);
    const auto qos = qos_class_self();
    std::thread worker([&] {
        pthread_set_qos_class_self_np(qos, 0);
        waitAtDepth(160, ready, stop);
    });
    const auto threadID = pthread_mach_thread_np(worker.native_handle());
    const auto started
        = dispatch_semaphore_wait(ready, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
    ThreadMetadataCache cache;
    bool nativeCaptured = false;
    auto captured = dispatch_semaphore_create(0);
    std::vector<std::uintptr_t> flutter;
    SamplingProfiler sampler(
        [&](const Backtrace &bt) {
            if (bt.threadMetadata.threadID == threadID && flutter.empty()
                && !bt.addresses.empty()) {
                flutter = bt.addresses;
                dispatch_semaphore_signal(captured);
            }
        },
        101, true);

    // -- Act --
    enumerateBacktracesForAllThreads(
        [&](const Backtrace &bt) {
            if (bt.threadMetadata.threadID == threadID && !bt.addresses.empty()) {
                nativeCaptured = true;
            }
        },
        &cache);
    sampler.startSampling();
    const auto sampled
        = dispatch_semaphore_wait(captured, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
    sampler.stopSampling();
    stop.store(true, std::memory_order_relaxed);
    worker.join();

    // -- Assert --
    XCTAssertEqual(started, 0L);
    XCTAssertEqual(sampled, 0L);
    XCTAssertFalse(nativeCaptured);
    XCTAssertEqual(flutter.size(), 128U);
    if (flutter.size() == 128) {
        XCTAssertNotEqual(flutter.front(), flutter.back());
        XCTAssertEqual(flutter[32], flutter.back());
    }
}

@end

#endif
