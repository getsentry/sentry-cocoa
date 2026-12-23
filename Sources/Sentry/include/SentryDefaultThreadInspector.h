#import "SentryCrashStackCursor.h"
#import "SentryCrashThread.h"
#import <Foundation/Foundation.h>
#include <stdbool.h>
#include <stdint.h>

@class SentryStacktraceBuilder;

#ifdef __cplusplus
extern "C" {
#endif

SentryStacktraceBuilder *_Nonnull sentryDefaultThreadInspectorCreateStacktraceBuilder(
    NSArray<NSString *> *_Nonnull inAppIncludes);

typedef struct SentryDefaultThreadInspectorThreadInfoBuffer
    SentryDefaultThreadInspectorThreadInfoBuffer;

SentryDefaultThreadInspectorThreadInfoBuffer *_Nullable sentryDefaultThreadInspectorCaptureThreads(
    bool captureStableThreadIDs);

void sentryDefaultThreadInspectorFreeThreadInfoBuffer(
    SentryDefaultThreadInspectorThreadInfoBuffer *_Nullable buffer);

unsigned int sentryDefaultThreadInspectorGetThreadCount(
    const SentryDefaultThreadInspectorThreadInfoBuffer *_Nonnull buffer);

SentryCrashThread sentryDefaultThreadInspectorGetCurrentThread(
    const SentryDefaultThreadInspectorThreadInfoBuffer *_Nonnull buffer);

SentryCrashThread sentryDefaultThreadInspectorGetThread(
    const SentryDefaultThreadInspectorThreadInfoBuffer *_Nonnull buffer, unsigned int index);

// Zero means the kernel thread ID was not captured.
uint64_t sentryDefaultThreadInspectorGetStableThreadID(
    const SentryDefaultThreadInspectorThreadInfoBuffer *_Nonnull buffer, unsigned int index);

SentryCrashStackEntry *_Nonnull sentryDefaultThreadInspectorGetStackEntries(
    SentryDefaultThreadInspectorThreadInfoBuffer *_Nonnull buffer, unsigned int index);

unsigned int sentryDefaultThreadInspectorGetStackLength(
    const SentryDefaultThreadInspectorThreadInfoBuffer *_Nonnull buffer, unsigned int index);

#ifdef __cplusplus
}
#endif
