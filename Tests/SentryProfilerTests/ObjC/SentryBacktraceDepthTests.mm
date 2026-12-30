#import "SentryProfilerTestConditionals.h"

#if SENTRY_PROFILER_TESTS_SUPPORTED && !__has_feature(thread_sanitizer)

#    import "SentryBacktrace.hpp"
#    import "SentryCompiler.h"
#    import "SentrySamplingProfiler.hpp"
#    import <XCTest/XCTest.h>
#    include <atomic>
#    include <chrono>
#    include <sys/mman.h>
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

// A missing callback alone could also mean the sampler skipped the worker.
- (void)assertDiscardedWalkForThread:(thread_t)threadID
                         flutterMode:(bool)flutterMode
                       expectedDepth:(size_t)expectedDepth
{
    ThreadHandle worker(threadID);
    const auto current = ThreadHandle::current();
    std::uintptr_t addresses[128];
    bool reachedEnd = true;
    const auto bounds = worker.stackBounds();
    // The worker stays in the same spin loop for both walks.
    const auto depth
        = backtrace(worker, *current, addresses, bounds, &reachedEnd, 128, 0, flutterMode);
    XCTAssertEqual(depth, expectedDepth);
    XCTAssertFalse(reachedEnd);

    ThreadMetadataCache cache;
    enumerateBacktracesForAllThreads(
        [&](const Backtrace &bt) { XCTAssertNotEqual(bt.threadMetadata.threadID, threadID); },
        &cache, flutterMode);
}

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
    [self assertDiscardedWalkForThread:threadID flutterMode:false expectedDepth:128];
    sampler.startSampling();
    const auto sampled
        = dispatch_semaphore_wait(captured, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
    sampler.stopSampling();
    stop.store(true, std::memory_order_relaxed);
    worker.join();

    // -- Assert --
    XCTAssertEqual(started, 0L);
    XCTAssertEqual(sampled, 0L);
    XCTAssertEqual(flutter.size(), 128U);
    if (flutter.size() == 128) {
        XCTAssertNotEqual(flutter.front(), flutter.back());
        XCTAssertEqual(flutter[32], flutter.back());
    }
}

#    if defined(__arm64__) && !__has_feature(address_sanitizer)
- (void)testSampling_whenFrameIsUnreadable_shouldDiscardPartialWalkInFlutterMode
{
    // -- Arrange --
    std::atomic_uint ready { 0 };
    std::atomic_uint stop { 0 };
    std::thread worker([&] {
        // Isolate a dummy frame on its own stack page. Its address passes the stack
        // bounds check, but the read fails after the walker records the PC.
        alignas(PAGE_MAX_SIZE) char page[PAGE_MAX_SIZE];
        if (mprotect(page, sizeof(page), PROT_NONE) != 0) {
            ready.store(2);
            return;
        }
        asm volatile("mov x9, x29\n"
                     "mov x29, %0\n"
                     "mov w10, #1\n"
                     "stlr w10, [%1]\n"
                     "1: ldar w10, [%2]\n"
                     "cbz w10, 1b\n"
                     "mov x29, x9\n"
            :
            : "r"(page), "r"(&ready), "r"(&stop)
            : "x9", "x10", "memory");
        XCTAssertEqual(mprotect(page, sizeof(page), PROT_READ | PROT_WRITE), 0);
    });
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(5);
    while (!ready.load() && std::chrono::steady_clock::now() < deadline) {
        std::this_thread::yield();
    }

    // -- Act & Assert --
    XCTAssertEqual(ready.load(), 1U);
    if (ready.load() == 1) {
        [self assertDiscardedWalkForThread:pthread_mach_thread_np(worker.native_handle())
                               flutterMode:true
                             expectedDepth:1];
    }
    stop.store(1);
    worker.join();
}
#    endif

@end

#endif
