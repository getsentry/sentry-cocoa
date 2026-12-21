#include "SentryBacktrace.hpp"

#if SENTRY_TARGET_PROFILING_SUPPORTED

#    include "SentryAsyncSafeLog.h"
#    include "SentryCompiler.h"
#    include "SentryMachLogging.hpp"
#    include "SentryMemory.h"
#    include "SentryStackBounds.hpp"
#    include "SentryStackFrame.hpp"
#    include "SentryThreadHandle.hpp"
#    include "SentryThreadMetadataCache.hpp"
#    include "SentryThreadSnapshot.h"
#    include "SentryThreadState.hpp"
#    include "SentryTime.h"
#    include <cassert>
#    include <cstring>
#    include <dispatch/dispatch.h>

using namespace sentry::profiling;
using namespace sentry::profiling::thread;

namespace {
ALWAYS_INLINE bool
isValidFrame(std::uintptr_t frame, const StackBounds &bounds, bool allow8ByteAlignedFrames = false)
{
    return bounds.contains(frame) && StackFrame::isAligned(frame, allow8ByteAlignedFrames);
}

constexpr std::size_t kMaxBacktraceDepth = 128;

class SuspensionAdmission final {
public:
    SuspensionAdmission() noexcept
        : acquired_(sentryThreadSuspensionTryAcquire())
    {
    }

    ~SuspensionAdmission()
    {
        if (acquired_) {
            sentryThreadSuspensionRelease();
        }
    }

    explicit
    operator bool() const noexcept
    {
        return acquired_;
    }

    SuspensionAdmission(const SuspensionAdmission &) = delete;
    SuspensionAdmission &operator=(const SuspensionAdmission &) = delete;

private:
    const bool acquired_;
};

} // namespace

namespace sentry {
namespace profiling {
    NOT_TAIL_CALLED NEVER_INLINE std::size_t
    backtrace(const ThreadHandle &targetThread, const ThreadHandle &callingThread,
        std::uintptr_t *addresses, const StackBounds &bounds, bool *reachedEndOfStackPtr,
        std::size_t maxDepth, std::size_t skip, bool allow8ByteAlignedFrames) noexcept
    {
        assert(addresses != nullptr);
        if (UNLIKELY(maxDepth == 0 || !bounds.isValid())) {
            return 0;
        }
        std::size_t depth = 0;
        MachineContext machineContext;
        if (fillThreadState(targetThread.nativeHandle(), &machineContext) != KERN_SUCCESS) {
            SENTRY_ASYNC_SAFE_LOG_ERROR("Failed to fill thread state");
            return 0;
        }
        if (LIKELY(skip == 0)) {
            addresses[depth++] = getPreviousInstructionAddress(getProgramCounter(&machineContext));
        } else {
            skip--;
        }
        if (LIKELY(depth < maxDepth)) {
            const auto lr = getLinkRegister(&machineContext);
            if (isValidFrame(lr, bounds)) {
                if (LIKELY(skip == 0)) {
                    addresses[depth++] = getPreviousInstructionAddress(lr);
                } else {
                    skip--;
                }
            }
        }
        std::uintptr_t current;
        if (UNLIKELY(callingThread == targetThread)) {
            current = reinterpret_cast<std::uintptr_t>(__builtin_frame_address(0));
        } else {
            current = getFrameAddress(&machineContext);
        }

        // Even if this bounds check passes, the frame pointer address could still be invalid if the
        // thread was suspended in an inconsistent state. The best we can do is to detect these
        // situations at symbolication time on the server and filter them out -- there's not an easy
        // architecture agnostic way to detect this on the client without a more complicated stack
        // unwinding implementation (e.g. DWARF)
        if (UNLIKELY(!isValidFrame(current, bounds, allow8ByteAlignedFrames))) {
            return 0;
        }

        bool reachedEndOfStack = false;
        while (depth < maxDepth) {
            const auto frame = reinterpret_cast<StackFrame *>(current);
            if (!sentryMemoryIsReadable(frame, sizeof(StackFrame))) {
                break;
            }
            if (LIKELY(skip == 0)) {
                addresses[depth++] = getPreviousInstructionAddress(frame->returnAddress);
            } else {
                skip--;
            }
            const auto next = reinterpret_cast<std::uintptr_t>(frame->next);
            if (StackFrame::canFollow(current, next)
                && isValidFrame(next, bounds, allow8ByteAlignedFrames)) {
                current = next;
            } else {
                reachedEndOfStack = true;
                break;
            }
        }

        if (LIKELY(reachedEndOfStackPtr != nullptr)) {
            *reachedEndOfStackPtr = reachedEndOfStack;
        }
        return depth;
    }

    void
    enumerateBacktracesForAllThreads(const std::function<void(const Backtrace &)> &f,
        ThreadMetadataCache *cache, bool flutterMode)
    {
        const auto pair = ThreadHandle::allExcludingCurrent();
        for (const auto &thread : pair.first) {
            Backtrace bt;

            // Log an empty stack for an idle thread, we don't need to walk the stack.
            if (thread->isIdle()) {
                bt.threadMetadata.threadID = thread->tid();
                bt.threadMetadata.priority = -1;
                f(bt);
                continue;
            }

            auto metadata = cache->metadataForThread(*thread);
            if (metadata.threadID == 0) {
                continue;
            } else {
                bt.threadMetadata = std::move(metadata);
            }

            // This function calls `pthread_from_mach_thread_np`, which takes a lock,
            // so we must read the value before suspending the thread to avoid risking
            // a deadlock. See the comment below.
            const auto stackBounds = thread->stackBounds();

            // ############################################
            // DEADLOCK WARNING: It is not safe to call any functions that acquire a
            // lock between here and `thread->resume()` -- this may cause a deadlock.
            //
            // Heap allocations are unsafe, because `nanov2_malloc` takes an unfair
            // lock.
            // libsystem_kernel.dylib`__ulock_wait + 8
            // frame #1: 0x000000020dfcd9ac libsystem_platform.dylib`_os_unfair_lock_lock_slow + 172
            // frame #2: 0x00000001aeabe1d8 libsystem_malloc.dylib`nanov2_allocate + 244
            // frame #3: 0x00000001aeabe080 libsystem_malloc.dylib`nanov2_malloc + 64
            //
            // Also pay special attention to functions that may end up calling any of the
            // pthread_*_np functions, which typically take a lock used by other
            // OS APIs like GCD. You can see the full list of functions that take the
            // lock by going here and searching for `_pthread_list_lock:
            // https://github.com/apple/darwin-libpthread/blob/master/src/pthread.c
            // ############################################
            bool reachedEndOfStack = false;
            std::uintptr_t addresses[kMaxBacktraceDepth];
            std::size_t depth = 0;
            {
                // Admission is nonblocking: a bulk inspector may already have suspended this
                // sampling thread, so waiting for that owner would deadlock the process.
                SuspensionAdmission admission;
                if (!admission || !thread->suspend()) {
                    continue;
                }

                depth = backtrace(*thread, *pair.second, addresses, stackBounds, &reachedEndOfStack,
                    kMaxBacktraceDepth, 0, flutterMode);

                thread->resume();
            }

            // ############################################
            // END DEADLOCK WARNING
            // ############################################
            // Flutter widget trees can exceed the depth limit. The walker fills the
            // buffer leaf first, so a full buffer still contains the hottest callers.
            // A shorter, incomplete walk (e.g. unreadable memory) is still discarded.
            if (reachedEndOfStack || (flutterMode && depth == kMaxBacktraceDepth)) {
                for (std::remove_const<decltype(depth)>::type i = 0; i < depth; i++) {
                    bt.addresses.push_back(addresses[i]);
                }
                f(bt);
            }
        }
    }

} // namespace profiling
} // namespace sentry

#endif
