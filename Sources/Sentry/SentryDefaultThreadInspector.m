#import "SentryDefaultThreadInspector.h"
#import "SentryCrashMachineContext.h"
#include "SentryCrashStackCursor_MachineContext.h"
#import "SentryCrashStackEntryMapper.h"
#import "SentryStacktraceBuilder.h"
#import "SentrySwift.h"
#include "SentryThreadSnapshot.h"
#include <mach/thread_info.h>
#include <stdlib.h>

// V9-only compatibility limits. Remove this helper when V9 is retired.
static const unsigned int maxSupportedThreads = 70;

typedef struct {
    SentryCrashThread thread;
    uint64_t stableThreadID;
    SentryCrashStackEntry stackEntries[MAX_STACKTRACE_LENGTH];
    unsigned int stackLength;
} SentryDefaultThreadInspectorThreadInfo;

struct SentryDefaultThreadInspectorThreadInfoBuffer {
    SentryCrashThread currentThread;
    unsigned int threadCount;
    SentryDefaultThreadInspectorThreadInfo threadInfos[70];
};

// Model construction is always outside the C capture suspension window.
SentryStacktraceBuilder *_Nonnull sentryDefaultThreadInspectorCreateStacktraceBuilder(
    NSArray<NSString *> *_Nonnull inAppIncludes)
{
    SentryInAppLogic *inAppLogic = [[SentryInAppLogic alloc] initWithInAppIncludes:inAppIncludes];
    SentryCrashStackEntryMapper *crashStackEntryMapper =
        [[SentryCrashStackEntryMapper alloc] initWithInAppLogic:inAppLogic];
    return [[SentryStacktraceBuilder alloc] initWithCrashStackEntryMapper:crashStackEntryMapper];
}

static unsigned int
getStackEntriesFromThread(SentryCrashThread thread, struct SentryCrashMachineContext *context,
    SentryCrashStackEntry *buffer, unsigned int maxEntries)
{
    sentrycrashmc_getContextForThread(thread, context, false);
    SentryCrashStackCursor stackCursor;

    sentrycrashsc_initWithMachineContext(&stackCursor, MAX_STACKTRACE_LENGTH, context);

    unsigned int entries = 0;
    while (stackCursor.advanceCursor(&stackCursor)) {
        if (entries == maxEntries) {
            break;
        }
        buffer[entries] = stackCursor.stackEntry;
        entries++;
    }

    return entries;
}

SentryDefaultThreadInspectorThreadInfoBuffer *_Nullable sentryDefaultThreadInspectorCaptureThreads(
    bool captureStableThreadIDs)
{
    SentryDefaultThreadInspectorThreadInfoBuffer *buffer
        = calloc(1, sizeof(SentryDefaultThreadInspectorThreadInfoBuffer));
    if (buffer == NULL) {
        return NULL;
    }

    SentryCrashMC_NEW_CONTEXT(context);
    buffer->currentThread = sentrycrashthread_self();

    thread_act_array_t suspendedThreads = NULL;
    mach_msg_type_number_t numSuspendedThreads = 0;

    // A different inspector or the sampling profiler may already be suspending this thread.
    // Skip this snapshot rather than risk the two collectors suspending each other.
    if (!sentryThreadSuspensionTryAcquire()) {
        free(buffer);
        return NULL;
    }
    sentrycrashmc_suspendEnvironment_upToMaxSupportedThreads(
        &suspendedThreads, &numSuspendedThreads, maxSupportedThreads);
    // DANGER: Do not try to allocate memory in the heap or call Objective-C code in this section.
    // Doing so when the threads are suspended may lead to deadlocks or crashes.

    for (unsigned int i = 0; i < numSuspendedThreads; i++) {
        SentryDefaultThreadInspectorThreadInfo *threadInfo = &buffer->threadInfos[i];
        threadInfo->thread = suspendedThreads[i];

        if (captureStableThreadIDs) {
            // Read the kernel ID while we still own the thread port, before resume releases it.
            thread_identifier_info_data_t info;
            mach_msg_type_number_t infoCount = THREAD_IDENTIFIER_INFO_COUNT;
            if (thread_info(
                    suspendedThreads[i], THREAD_IDENTIFIER_INFO, (thread_info_t)&info, &infoCount)
                == KERN_SUCCESS) {
                threadInfo->stableThreadID = info.thread_id;
            }
        }

        if (suspendedThreads[i] != buffer->currentThread) {
            threadInfo->stackLength = getStackEntriesFromThread(
                suspendedThreads[i], context, threadInfo->stackEntries, MAX_STACKTRACE_LENGTH);
        }
    }

    if (numSuspendedThreads > 0) {
        sentrycrashmc_resumeEnvironment(suspendedThreads, numSuspendedThreads);
    }
    sentryThreadSuspensionRelease();
    // DANGER END: You may call Objective-C code again or allocate memory.

    buffer->threadCount = numSuspendedThreads;
    return buffer;
}

void
sentryDefaultThreadInspectorFreeThreadInfoBuffer(
    SentryDefaultThreadInspectorThreadInfoBuffer *_Nullable buffer)
{
    free(buffer);
}

unsigned int
sentryDefaultThreadInspectorGetThreadCount(
    const SentryDefaultThreadInspectorThreadInfoBuffer *_Nonnull buffer)
{
    return buffer->threadCount;
}

SentryCrashThread
sentryDefaultThreadInspectorGetCurrentThread(
    const SentryDefaultThreadInspectorThreadInfoBuffer *_Nonnull buffer)
{
    return buffer->currentThread;
}

SentryCrashThread
sentryDefaultThreadInspectorGetThread(
    const SentryDefaultThreadInspectorThreadInfoBuffer *_Nonnull buffer, unsigned int index)
{
    return buffer->threadInfos[index].thread;
}

uint64_t
sentryDefaultThreadInspectorGetStableThreadID(
    const SentryDefaultThreadInspectorThreadInfoBuffer *_Nonnull buffer, unsigned int index)
{
    return buffer->threadInfos[index].stableThreadID;
}

SentryCrashStackEntry *_Nonnull sentryDefaultThreadInspectorGetStackEntries(
    SentryDefaultThreadInspectorThreadInfoBuffer *_Nonnull buffer, unsigned int index)
{
    return buffer->threadInfos[index].stackEntries;
}

unsigned int
sentryDefaultThreadInspectorGetStackLength(
    const SentryDefaultThreadInspectorThreadInfoBuffer *_Nonnull buffer, unsigned int index)
{
    return buffer->threadInfos[index].stackLength;
}
