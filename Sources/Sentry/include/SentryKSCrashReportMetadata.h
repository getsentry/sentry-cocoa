#ifndef SENTRY_KSCRASH_REPORT_METADATA_H
#define SENTRY_KSCRASH_REPORT_METADATA_H

#include <stdbool.h>
#include <stdint.h>

typedef struct {
    char runID[37];
    double timestamp;
} SentryKSCrashReportMetadata;

/** Reads timing metadata from at most the first 512 bytes of a stored report. */
bool sentrykscrash_readReportMetadata(const char *_Nonnull reportsPath,
    const char *_Nonnull appName, int64_t reportID, SentryKSCrashReportMetadata *_Nonnull metadata);

/** Reads the System monitor initialization time in seconds since the Unix epoch. */
bool sentrykscrash_readSystemStartTime(const char *_Nonnull path, double *_Nonnull startTime);

#endif
