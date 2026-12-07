#!/bin/bash
set -euo pipefail

# Disable SC1091 because it won't work with pre-commit
# shellcheck source=./scripts/ci-utils.sh disable=SC1091
source "$(cd "$(dirname "$0")" && pwd)/ci-utils.sh"

if [ -z "$GITHUB_RUN_ID" ]; then
  log_error "GITHUB_RUN_ID is not set. Exiting script."
  exit 1
fi

# The root Package.swift files build from source and have no binary targets.
# Only the binary distribution manifest carries xcframework checksums.
PACKAGE_FILE="./distribution/apple-binaries/Package.swift"
if [ ! -f "$PACKAGE_FILE" ]; then
    log_error "$PACKAGE_FILE not found"
    exit 1
fi

# Each entry pairs the xcframework zip filename with the comment marker used
# in the manifest (e.g. `checksum: "…" //Sentry-Static`).
ZIPS_AND_MARKERS=(
    "Sentry.xcframework.zip|Sentry-Static"
    "SentryObjC-Static.xcframework.zip|SentryObjC-Static"
)

os=$(uname)
# Craft pre-release command runs on an ubuntu machine
# and `sed` needs an extra argument for macOS.
if [ "$os" == "Linux" ]; then
    sed_inplace=( -i )
else
    sed_inplace=( -i "" )
fi

for entry in "${ZIPS_AND_MARKERS[@]}"; do
    zip="${entry%%|*}"
    marker="${entry##*|}"
    zip_path="XCFrameworkBuildPath/${zip}"
    if [ ! -f "$zip_path" ]; then
        log_error "Missing ${marker}: ${zip_path} not found"
        exit 1
    fi
    if ! grep -q "checksum: \".*\" //${marker}$" "$PACKAGE_FILE"; then
        log_error "No ${marker} checksum found in $PACKAGE_FILE"
        exit 1
    fi
    checksum=$(shasum -a 256 "$zip_path" | awk '{print $1}')
    sed "${sed_inplace[@]}" "s/checksum: \".*\" \/\/${marker}$/checksum: \"${checksum}\" \/\/${marker}/" "$PACKAGE_FILE"
done

echo "$GITHUB_RUN_ID" > .github/last-release-runid
