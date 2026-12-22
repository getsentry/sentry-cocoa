#!/usr/bin/env bash

# Shared utility functions for build scripts.
# This file is intended to be sourced from other scripts.
# Requires ci-utils.sh to be sourced first.

# Read a value from an xcconfig file by exact key match.
#
# Usage: read_xcconfig_value --key <key> --file <xcconfig_file>
read_xcconfig_value() {
    local key="" file=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --key)  key="$2";  shift 2 ;;
            --file) file="$2"; shift 2 ;;
            *)      log_error "read_xcconfig_value: unknown arg: $1"; return 1 ;;
        esac
    done
    awk -F ' *= *' -v key="$key" '$1 == key { print $2; exit }' "$file"
}

# Read a value from an xcconfig file, exit with an error if the key is missing or empty.
#
# Usage: read_xcconfig_value_or_exit --key <key> --file <xcconfig_file>
read_xcconfig_value_or_exit() {
    local value
    value="$(read_xcconfig_value "$@")"
    if [ -z "$value" ]; then
        log_error "xcconfig lookup failed for: $*"
        exit 1
    fi
    printf '%s' "$value"
}

# Read the full SDK version, including pre-release and build metadata, from SentryMeta.swift.
# Versioning.xcconfig cannot hold it: Utils/VersionBump strips the pre-release suffix there.
#
# Usage: read_sdk_version_or_exit --file <SentryMeta.swift>
read_sdk_version_or_exit() {
    local file=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --file) file="$2"; shift 2 ;;
            *)      log_error "read_sdk_version_or_exit: unknown arg: $1"; exit 1 ;;
        esac
    done
    local version
    version="$(sed -n 's/.*static var versionString = "\([^"]*\)".*/\1/p' "$file" | head -n 1)"
    if [ -z "$version" ]; then
        log_error "No SDK version found in $file"
        exit 1
    fi
    printf '%s' "$version"
}

# Swift accepts only a dotted numeric user module version, not pre-release or build suffixes.
swift_user_module_version() {
    local version="${1%%[-+]*}"
    if [[ ! "$version" =~ ^[0-9]+(\.[0-9]+){0,3}$ ]]; then
        log_error "Invalid Swift user module version: $version"
        exit 1
    fi
    printf '%s' "$version"
}

# Usage: read_swift_user_module_version --file <Versioning.xcconfig>
read_swift_user_module_version() {
    local version
    version="$(read_xcconfig_value_or_exit --key MARKETING_VERSION "$@")"
    swift_user_module_version "$version"
}
