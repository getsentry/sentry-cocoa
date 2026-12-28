#import "SentryStacktraceBuilder.h"
#import "SentryCrashStackEntryMapper.h"
#import "SentryFrame.h"
#import "SentryLogC.h"
#import "SentrySwift.h"
#import <dlfcn.h>
#import <pthread.h>
#if __has_include(<ptrauth.h>)
#    include <ptrauth.h>
#endif

NS_ASSUME_NONNULL_BEGIN

// MARK: - Capture boundary

typedef struct {
    uintptr_t framePointer;
    uintptr_t returnAddress;
} SentryCaptureBoundary;

// A thread rarely has more than two live boundaries: one from an instrumented call such as a
// swizzled method, and one from a capture API that user code calls beneath it.
#define SENTRY_MAX_CAPTURE_BOUNDARIES 4

typedef struct {
    // Ordered from the oldest frame (highest address) to the youngest (lowest address).
    SentryCaptureBoundary entries[SENTRY_MAX_CAPTURE_BOUNDARIES];
    uint8_t count;
} SentryCaptureBoundaries;

static _Thread_local SentryCaptureBoundaries sentryCaptureBoundaries;

// Bounds the frame-pointer walk. The boundary sits a few dozen frames above the capture at most.
static const int kSentryMaxBoundaryWalkDepth = 256;

typedef struct {
    uintptr_t low;
    uintptr_t high;
} SentryStackBounds;

static inline SentryStackBounds
sentryCurrentStackBounds(void)
{
    pthread_t thread = pthread_self();
    uintptr_t high = (uintptr_t)pthread_get_stackaddr_np(thread);
    return (SentryStackBounds) { .low = high - pthread_get_stacksize_np(thread), .high = high };
}

static inline bool
sentryIsFrameRecordOnStack(uintptr_t framePointer, SentryStackBounds bounds)
{
    return framePointer > bounds.low && framePointer <= bounds.high - 2 * sizeof(uintptr_t)
        && (framePointer & (sizeof(uintptr_t) - 1)) == 0;
}

static inline uintptr_t
sentryStripReturnAddress(uintptr_t address)
{
#if __has_feature(ptrauth_returns)
    return (uintptr_t)ptrauth_strip((void *)address, ptrauth_key_return_address);
#elif defined(__arm64__)
    // Without arm64e pointer authentication, the upper bits are always zero.
    return address & 0x0000000FFFFFFFFFULL;
#else
    return address;
#endif
}

static inline uintptr_t
sentryStripFramePointer(uintptr_t framePointer)
{
#if defined(__LP64__)
    // Swift sets bit 60 of the saved frame pointer to flag the frame of an async function.
    return framePointer & ~(1ULL << 60);
#else
    return framePointer;
#endif
}

/**
 * Finds the youngest boundary that is still a frame on the current thread's frame-pointer chain,
 * walking up from @c startFramePointer. Apple's ABIs require frame pointers, so every frame record
 * holds the caller's frame pointer at offset 0 and the return address at offset 1.
 *
 * A boundary whose function returned is not on the chain anymore. If another frame reuses its
 * address, the return address differs, unless the same call site called it again.
 */
static bool
sentryFindLiveCaptureBoundary(uintptr_t startFramePointer, SentryCaptureBoundary *result)
{
    const SentryCaptureBoundaries *boundaries = &sentryCaptureBoundaries;
    if (boundaries->count == 0) {
        return false;
    }

    SentryStackBounds bounds = sentryCurrentStackBounds();
    uintptr_t oldestFramePointer = boundaries->entries[0].framePointer;
    uintptr_t framePointer = startFramePointer;
    for (int depth = 0; depth < kSentryMaxBoundaryWalkDepth; depth++) {
        // The stack grows down, so a frame above the oldest boundary is past all of them.
        if (framePointer > oldestFramePointer
            || !sentryIsFrameRecordOnStack(framePointer, bounds)) {
            return false;
        }
        for (int i = boundaries->count - 1; i >= 0; i--) {
            SentryCaptureBoundary boundary = boundaries->entries[i];
            if (boundary.framePointer != framePointer) {
                continue;
            }
            uintptr_t returnAddress = sentryStripReturnAddress(((uintptr_t *)framePointer)[1]);
            if (returnAddress == boundary.returnAddress) {
                *result = boundary;
                return true;
            }
            break;
        }
        uintptr_t next = sentryStripFramePointer(((uintptr_t *)framePointer)[0]);
        if (next <= framePointer) {
            return false;
        }
        framePointer = next;
    }
    return false;
}

/**
 * Records the frame at @c markedFramePointer as a boundary. Its return address points into the
 * function that called the marked function, which is the first frame to keep.
 */
static void
sentryPushCaptureBoundary(uintptr_t markedFramePointer)
{
    if (!sentryIsFrameRecordOnStack(markedFramePointer, sentryCurrentStackBounds())) {
        return;
    }

    SentryCaptureBoundaries *boundaries = &sentryCaptureBoundaries;
    // Boundaries at or below the marked frame belong to functions that already returned.
    while (boundaries->count > 0
        && boundaries->entries[boundaries->count - 1].framePointer <= markedFramePointer) {
        boundaries->count--;
    }
    if (boundaries->count == SENTRY_MAX_CAPTURE_BOUNDARIES) {
        // The youngest boundary is the one a capture uses, so drop the oldest.
        memmove(&boundaries->entries[0], &boundaries->entries[1],
            (SENTRY_MAX_CAPTURE_BOUNDARIES - 1) * sizeof(SentryCaptureBoundary));
        boundaries->count--;
    }
    boundaries->entries[boundaries->count++] = (SentryCaptureBoundary) {
        .framePointer = markedFramePointer,
        .returnAddress = sentryStripReturnAddress(((uintptr_t *)markedFramePointer)[1]),
    };
}

// The functions below read their own frame record to find the frame of their caller. They must not
// be inlined or tail-called, because they would then read the frame of a different function.

__attribute__((noinline, disable_tail_calls)) void
sentry_mark_capture_boundary(void)
{
    uintptr_t ownFramePointer = (uintptr_t)__builtin_frame_address(0);
    sentryPushCaptureBoundary(sentryStripFramePointer(((uintptr_t *)ownFramePointer)[0]));
}

__attribute__((noinline, disable_tail_calls)) void
sentry_mark_capture_boundary_if_none(void)
{
    uintptr_t ownFramePointer = (uintptr_t)__builtin_frame_address(0);
    SentryCaptureBoundary boundary;
    if (sentryFindLiveCaptureBoundary(ownFramePointer, &boundary)) {
        return;
    }
    sentryPushCaptureBoundary(sentryStripFramePointer(((uintptr_t *)ownFramePointer)[0]));
}

__attribute__((noinline, disable_tail_calls)) uintptr_t
sentry_capture_boundary_return_address(void)
{
    SentryCaptureBoundary boundary;
    if (!sentryFindLiveCaptureBoundary((uintptr_t)__builtin_frame_address(0), &boundary)) {
        return 0;
    }
    return boundary.returnAddress;
}

/**
 * Removes the frames that are younger than the capture boundary from a youngest-to-oldest list of
 * return addresses. Returns the list unchanged if there is no live boundary.
 */
static NSArray<NSNumber *> *
sentryTrimToCaptureBoundary(NSArray<NSNumber *> *addresses)
{
    uintptr_t returnAddress = sentry_capture_boundary_return_address();
    if (returnAddress == 0) {
        return addresses;
    }
    NSUInteger count = addresses.count;
    for (NSUInteger i = 0; i < count; i++) {
        uintptr_t address = (uintptr_t)addresses[i].unsignedLongLongValue;
        if (sentryStripReturnAddress(address) != returnAddress) {
            continue;
        }
        return i == 0 ? addresses : [addresses subarrayWithRange:NSMakeRange(i, count - i)];
    }
    return addresses;
}

@interface SentryStacktraceBuilder ()

@property (nonatomic, strong) SentryCrashStackEntryMapper *crashStackEntryMapper;
@property (nonatomic, strong) SentryKSCrashCurrentThreadStackProvider *currentThreadStackProvider;

@end

@implementation SentryStacktraceBuilder

- (id)initWithCrashStackEntryMapper:(SentryCrashStackEntryMapper *)crashStackEntryMapper
{
    if (self = [super init]) {
        self.crashStackEntryMapper = crashStackEntryMapper;
        self.currentThreadStackProvider = [[SentryKSCrashCurrentThreadStackProvider alloc] init];
    }
    return self;
}

- (SENTRY_SWIFT_MIGRATION_ID(
    SentryStacktrace))buildStackTraceFromAddresses:(NSArray<NSNumber *> *)addresses
{
    NSMutableArray<SentryFrame *> *frames = [NSMutableArray arrayWithCapacity:addresses.count];
    for (NSNumber *address in addresses) {
        SentryFrame *frame =
            [self.crashStackEntryMapper mapAddress:(uintptr_t)address.unsignedLongLongValue];
        [frames addObject:frame];
    }

    return [SentryStacktraceBuilder buildStacktraceFromFrames:frames];
}

- (SENTRY_SWIFT_MIGRATION_ID(SentryStacktrace))buildStacktraceForCurrentThread
{
    return [self
        buildStackTraceFromAddresses:sentryTrimToCaptureBoundary(
                                         [self.currentThreadStackProvider captureStackEntries])];
}

- (nullable SENTRY_SWIFT_MIGRATION_ID(SentryStacktrace))buildStacktraceForCurrentThreadAsyncUnsafe
{
    SENTRY_LOG_DEBUG(@"Building async-unsafe stack trace...");
    return [self
        buildStackTraceFromAddresses:sentryTrimToCaptureBoundary(
                                         [self.currentThreadStackProvider captureStackEntries])];
}

+ (SENTRY_SWIFT_MIGRATION_ID(
    SentryStacktrace))buildStacktraceFromFrames:(NSArray<SentryFrame *> *)frames
{
    NSArray<SentryFrame *> *framesCleared = [SentryFrameRemover removeNonSdkFrames:frames];

    // The frames must be ordered from caller to callee, or oldest to youngest
    NSArray<SentryFrame *> *framesReversed = [[framesCleared reverseObjectEnumerator] allObjects];

    return [[SentryStacktrace alloc] initWithFrames:framesReversed registers:@{ }];
}

@end

NS_ASSUME_NONNULL_END
