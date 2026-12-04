#!/bin/bash
set -euo pipefail

# This script is used to verify the xcframework checksums in the binary distribution manifest
# and the last-release-runid in .github/last-release-runid.
# It is used to verify the outputs of the update-package-sha.sh script.

# Disable SC1091 because it won't work with pre-commit
# shellcheck source=./scripts/ci-utils.sh disable=SC1091
source "$(cd "$(dirname "$0")" && pwd)/ci-utils.sh"

usage() {
    cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Verify the checksums of xcframework zips in distribution/apple-binaries/Package.swift
and the last-release-runid. Used to validate the outputs of update-package-sha.sh.

OPTIONS:
    --static-checksum <sha256>             Expected Sentry-Static checksum (required)
    --sentryobjc-static-checksum <sha256>  Expected SentryObjC-Static checksum (required)
    --last-release-runid <id>              Expected GitHub Actions run ID (required)

EOF
    exit 1
}

# Parse command line arguments
EXPECTED_STATIC_CHECKSUM=""
EXPECTED_SENTRYOBJC_STATIC_CHECKSUM=""
EXPECTED_LAST_RELEASE_RUNID=""

while [[ $# -gt 0 ]]; do
    case $1 in
    --static-checksum)
        EXPECTED_STATIC_CHECKSUM="$2"
        shift 2
        ;;
    --sentryobjc-static-checksum)
        EXPECTED_SENTRYOBJC_STATIC_CHECKSUM="$2"
        shift 2
        ;;
    --last-release-runid)
        EXPECTED_LAST_RELEASE_RUNID="$2"
        shift 2
        ;;
    *)
        log_error "Unknown option: $1"
        usage
        ;;
    esac
done

# Validate required arguments
if [ -z "$EXPECTED_STATIC_CHECKSUM" ]; then
    log_error "--static-checksum is required"
    usage
fi

if [ -z "$EXPECTED_SENTRYOBJC_STATIC_CHECKSUM" ]; then
    log_error "--sentryobjc-static-checksum is required"
    usage
fi

if [ -z "$EXPECTED_LAST_RELEASE_RUNID" ]; then
    log_error "--last-release-runid is required"
    usage
fi

# The root Package.swift files build from source and have no binary targets.
DIST_PACKAGE="./distribution/apple-binaries/Package.swift"
if [ ! -f "$DIST_PACKAGE" ]; then
    log_error "$DIST_PACKAGE not found"
    exit 1
fi

log_info "Verifying checksums in $DIST_PACKAGE"

UPDATED_PACKAGE_SHA=$(grep "checksum.*//Sentry-Static$" "$DIST_PACKAGE" | cut -d '"' -f 2)
if [ "$UPDATED_PACKAGE_SHA" != "$EXPECTED_STATIC_CHECKSUM" ]; then
    log_error "Expected static checksum to be $EXPECTED_STATIC_CHECKSUM but got $UPDATED_PACKAGE_SHA in $DIST_PACKAGE"
    exit 1
fi

UPDATED_PACKAGE_SHA=$(grep "checksum.*//SentryObjC-Static$" "$DIST_PACKAGE" | cut -d '"' -f 2)
if [ "$UPDATED_PACKAGE_SHA" != "$EXPECTED_SENTRYOBJC_STATIC_CHECKSUM" ]; then
    log_error "Expected SentryObjC-Static checksum to be $EXPECTED_SENTRYOBJC_STATIC_CHECKSUM but got $UPDATED_PACKAGE_SHA in $DIST_PACKAGE"
    exit 1
fi

log_info "✓ All checksums verified in $DIST_PACKAGE"

log_info "Verify last-release-runid"
LAST_RELEASE_RUNID=$(cat .github/last-release-runid)
if [ "$LAST_RELEASE_RUNID" != "$EXPECTED_LAST_RELEASE_RUNID" ]; then
    log_error "Expected last-release-runid to be $EXPECTED_LAST_RELEASE_RUNID but got $LAST_RELEASE_RUNID"
    exit 1
fi
