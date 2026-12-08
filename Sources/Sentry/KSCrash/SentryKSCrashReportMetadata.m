#import "SentryKSCrashReportMetadata.h"
#include "KSJSONCodec.h"
#import "SentryDateUtils.h"
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <uuid/uuid.h>

enum {
    ReportPrefixLength = 512,
    StopDecoding = 999, // A callback result outside the KSJSON error codes.
    SystemSidecarSize = 2984,
    SystemWallClockOffset = 2968,
};

typedef struct {
    SentryKSCrashReportMetadata metadata;
    char timestampString[32];
    uint64_t numericTimestamp;
    bool hasNumericTimestamp;
    bool hasVersion;
    bool usesMicroseconds;
    bool inReport;
    bool complete;
    int depth;
} ReportHeader;

static ssize_t
readPrefix(const char *path, void *buffer, size_t length)
{
    int fd = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK);
    if (fd < 0) {
        return -1;
    }

    ssize_t count;
    do {
        count = read(fd, buffer, length);
    } while (count < 0 && errno == EINTR);
    close(fd);
    return count;
}

static int
beginObject(const char *name, void *context)
{
    ReportHeader *header = context;
    if (header->depth == 1) {
        header->inReport = name != NULL && strcmp(name, "report") == 0;
    }
    header->depth++;
    return KSJSON_OK;
}

static int
endContainer(void *context)
{
    ReportHeader *header = context;
    if (header->inReport && header->depth == 2) {
        header->complete = true;
        return StopDecoding;
    }
    header->depth--;
    return KSJSON_OK;
}

static int
endData(__unused void *context)
{
    return KSJSON_OK;
}

static int
readString(const char *name, const char *value, void *context)
{
    ReportHeader *header = context;
    if (!header->inReport || header->depth != 2 || name == NULL) {
        return KSJSON_OK;
    }
    if (strcmp(name, "run_id") == 0) {
        uuid_t uuid;
        if (strlen(value) != sizeof(header->metadata.runID) - 1 || uuid_parse(value, uuid) != 0) {
            return StopDecoding;
        }
        memcpy(header->metadata.runID, value, sizeof(header->metadata.runID));
    } else if (strcmp(name, "version") == 0) {
        char *end;
        long major = strtol(value, &end, 10);
        if (end == value || *end != '.') {
            return StopDecoding;
        }
        const char *minorStart = end + 1;
        long minor = strtol(minorStart, &end, 10);
        if (end == minorStart || *end != '.') {
            return StopDecoding;
        }
        // KSCrashReportFixer interprets numeric timestamps before 3.3.0 as seconds.
        header->usesMicroseconds = major > 3 || (major == 3 && minor >= 3);
        header->hasVersion = true;
    } else if (strcmp(name, "timestamp") == 0) {
        size_t length = strlen(value);
        if (length == 0 || length >= sizeof(header->timestampString)) {
            return StopDecoding;
        }
        memcpy(header->timestampString, value, length + 1);
        header->hasNumericTimestamp = false;
    }
    return KSJSON_OK;
}

static int
readUnsigned(const char *name, uint64_t value, void *context)
{
    ReportHeader *header = context;
    if (header->inReport && header->depth == 2 && name != NULL && strcmp(name, "timestamp") == 0) {
        header->numericTimestamp = value;
        header->hasNumericTimestamp = true;
        header->timestampString[0] = '\0';
    }
    return KSJSON_OK;
}

static int
readInteger(const char *name, int64_t value, void *context)
{
    ReportHeader *header = context;
    if (value < 0 && header->inReport && header->depth == 2) {
        return StopDecoding;
    }
    return readUnsigned(name, (uint64_t)value, context);
}

static int
ignoreNull(__unused const char *name, __unused void *context)
{
    return KSJSON_OK;
}

static int
ignoreBoolean(__unused const char *name, __unused bool value, __unused void *context)
{
    // Finalized reports may include a boolean named "finalized" in the header.
    return KSJSON_OK;
}

static int
readFloat(__unused const char *name, __unused double value, void *context)
{
    ReportHeader *header = context;
    return header->inReport && header->depth == 2 ? StopDecoding : KSJSON_OK;
}

static int
beginArray(__unused const char *name, void *context)
{
    ReportHeader *header = context;
    if (header->depth == 0) {
        return StopDecoding;
    }
    header->depth++;
    return KSJSON_OK;
}

bool
sentrykscrash_readReportMetadata(const char *reportsPath, const char *appName, int64_t reportID,
    SentryKSCrashReportMetadata *metadata)
{
    char path[PATH_MAX];
    int pathLength = snprintf(path, sizeof(path), "%s/%s-report-%016llx.json", reportsPath, appName,
        (unsigned long long)reportID);
    if (pathLength < 0 || (size_t)pathLength >= sizeof(path)) {
        return false;
    }

    char prefix[ReportPrefixLength];
    ssize_t length = readPrefix(path, prefix, sizeof(prefix));
    if (length <= 0) {
        return false;
    }

    ReportHeader header = { 0 };
    char strings[ReportPrefixLength];
    KSJSONDecodeCallbacks callbacks = {
        .onBooleanElement = ignoreBoolean,
        .onFloatingPointElement = readFloat,
        .onIntegerElement = readInteger,
        .onUnsignedIntegerElement = readUnsigned,
        .onNullElement = ignoreNull,
        .onStringElement = readString,
        .onBeginObject = beginObject,
        .onBeginArray = beginArray,
        .onEndContainer = endContainer,
        .onEndData = endData,
    };
    ksjson_decode(prefix, (int)length, strings, sizeof(strings), &callbacks, &header, NULL);
    if (!header.complete || header.metadata.runID[0] == '\0') {
        return false;
    }

    if (header.hasNumericTimestamp && header.hasVersion && header.numericTimestamp <= INT64_MAX) {
        // Match Sentry's millisecond ISO 8601 parser on the full report path.
        header.metadata.timestamp = header.usesMicroseconds
            ? (double)(header.numericTimestamp / 1000) / 1000.0
            : (double)header.numericTimestamp;
    } else if (header.timestampString[0] != '\0') {
        NSString *timestamp = @(header.timestampString);
        NSDate *date = timestamp == nil ? nil : sentry_fromIso8601String(timestamp);
        if (date == nil) {
            return false;
        }
        header.metadata.timestamp = date.timeIntervalSince1970;
    } else {
        return false;
    }

    *metadata = header.metadata;
    return true;
}

bool
sentrykscrash_readSystemStartTime(const char *path, double *startTime)
{
    // KSCrash 2.6.1 KSCrash_SystemData, version 1. Its binary layout is private to
    // the recorder. A different version or a partial file uses the full report reader.
    uint8_t bytes[SystemSidecarSize];
    if (readPrefix(path, bytes, sizeof(bytes)) != SystemSidecarSize) {
        return false;
    }
    uint32_t magic;
    memcpy(&magic, bytes, sizeof(magic));
    if (magic != 0x6B737973 || bytes[sizeof(magic)] != 1) {
        return false;
    }
    uint64_t wallClock;
    memcpy(&wallClock, bytes + SystemWallClockOffset, sizeof(wallClock));
    *startTime = (double)wallClock / 1000000000.0;
    return true;
}
