#import "SentryProfilerTestConditionals.h"

#if SENTRY_PROFILER_TESTS_SUPPORTED && defined(__arm64__) && !__has_feature(thread_sanitizer)

#    import "SentryBacktrace.hpp"
#    import "SentrySamplingProfiler.hpp"
#    import <XCTest/XCTest.h>
#    include <atomic>
#    include <thread>

using namespace sentry::profiling;

@interface SentryBacktraceAlignmentTests : XCTestCase
@end

@implementation SentryBacktraceAlignmentTests

- (std::vector<std::uintptr_t>)sampleWithFlutterMode:(bool)enabled
                                     wordAlignedLeaf:(bool)wordAlignedLeaf
{
    std::atomic_uint stop { 0 };
    std::thread worker([&] {
        // Model Dart's extra stack word between an aligned leaf and its 8-byte-aligned
        // caller. Keep SP aligned and restore FP before returning to compiler-generated code.
        alignas(16) std::uintptr_t frames[] = { 0, 0x1114, 0, 0, 0x2224 };
        frames[0] = reinterpret_cast<std::uintptr_t>(&frames[3]);
        asm volatile("mov x9, x29\n"
                     "mov x29, %0\n"
                     "1: ldar w10, [%1]\n"
                     "cbz w10, 1b\n"
                     "mov x29, x9\n"
            :
            : "r"(wordAlignedLeaf ? &frames[3] : frames), "r"(&stop)
            : "x9", "x10", "memory");
    });
    const auto threadID = pthread_mach_thread_np(worker.native_handle());
    const auto expectedReturnAddress = wordAlignedLeaf ? 0x2220U : 0x1110U;
    auto captured = dispatch_semaphore_create(0);
    std::vector<std::uintptr_t> addresses;
    SamplingProfiler sampler(
        [&](const Backtrace &bt) {
            if (bt.threadMetadata.threadID == threadID && addresses.empty()
                && bt.addresses.size() >= 2 && bt.addresses[1] == expectedReturnAddress) {
                addresses = bt.addresses;
                dispatch_semaphore_signal(captured);
            }
        },
        101, enabled);
    sampler.startSampling();
    const auto result
        = dispatch_semaphore_wait(captured, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
    sampler.stopSampling();
    stop.store(1);
    worker.join();
    XCTAssertEqual(result, 0L);
    return addresses;
}

- (void)testSampling_whenCallerIsWordAligned_shouldFollowItOnlyInFlutterMode
{
    // -- Act --
    const auto native = [self sampleWithFlutterMode:false wordAlignedLeaf:false];
    const auto flutter = [self sampleWithFlutterMode:true wordAlignedLeaf:false];

    // -- Assert --
    XCTAssertEqual(native.size(), 2U);
    XCTAssertEqual(flutter.size(), 3U);
    if (flutter.size() == 3) {
        XCTAssertEqual(flutter.back(), 0x2220U);
    }
}

- (void)testSampling_whenLeafIsWordAligned_shouldCaptureItInFlutterMode
{
    // -- Act --
    const auto flutter = [self sampleWithFlutterMode:true wordAlignedLeaf:true];

    // -- Assert --
    XCTAssertEqual(flutter.size(), 2U);
}

@end

#endif
