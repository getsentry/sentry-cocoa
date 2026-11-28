#!/bin/bash
set -euo pipefail

# Checks whether a SwiftPM build compiled the MetricManager code path of the SDK. The code is
# gated at compile time on the MetricKit SDK version, so a wrong gate either breaks the build on
# older SDKs or silently drops MetricManager support on newer ones. This script catches the latter.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./ci-utils.sh disable=SC1091
source "$SCRIPT_DIR/ci-utils.sh"

BUILD_PATH=""
EXPECT=""

usage() {
    log_info "Usage: $0"
    log_info "  -b, --build-path <path>       SwiftPM build directory, e.g. .build (required)"
    log_info "  -e, --expect <present|absent> Whether MetricManager code must be compiled in (required)"
    exit 1
}

while [[ $# -gt 0 ]]; do
    case $1 in
        -b|--build-path) BUILD_PATH="$2"; shift 2 ;;
        -e|--expect) EXPECT="$2"; shift 2 ;;
        *) usage ;;
    esac
done

if [ -z "$BUILD_PATH" ]; then
    log_error "Error: --build-path is required"
    usage
fi

if [ "$EXPECT" != "present" ] && [ "$EXPECT" != "absent" ]; then
    log_error "Error: --expect must be 'present' or 'absent'"
    usage
fi

# The native and the swift-build build systems name object files differently:
# SentryMetricManager.swift.o and SentryMetricManager.o.
OBJECTS=$(find "$BUILD_PATH" -type f -name 'SentryMetricManager*.o')
if [ -z "$OBJECTS" ]; then
    log_error "Error: no object file for SentryMetricManager.swift found in $BUILD_PATH"
    exit 1
fi

ACTUAL="absent"
while IFS= read -r object; do
    SYMBOLS=$(nm -j "$object")
    if grep -q "SentryMetricManager" <<< "$SYMBOLS"; then
        ACTUAL="present"
    fi
done <<< "$OBJECTS"

if [ "$ACTUAL" != "$EXPECT" ]; then
    log_error "Error: expected MetricManager code to be $EXPECT, but it is $ACTUAL"
    exit 1
fi

log_info "MetricManager code is $ACTUAL as expected"
