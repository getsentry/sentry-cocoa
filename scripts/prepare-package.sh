#!/usr/bin/env bash

set -euo pipefail

# Disable SC1091 because it won't work with pre-commit
# shellcheck source=./scripts/ci-utils.sh disable=SC1091
source "$(cd "$(dirname "$0")" && pwd)/ci-utils.sh"

DEFAULT_PACKAGE_FILE="distribution/apple-binaries/Package.swift"

usage() {
    cat <<EOF
Usage: $(basename "$0") [options]

Prepare the binary distribution manifest for CI builds by pointing its
binary targets at locally built XCFramework zips.

The root Package*.swift manifests build from source and have no binary
targets, so they never need preparing.

OPTIONS:
    --package-file PATH              Manifest to rewrite (default: $DEFAULT_PACKAGE_FILE)
    --remove-duplicate true|false    Remove the SentryObjC-Static product and target, so only
                                     Sentry.xcframework.zip is required (default: false)
    --change-path true|false         Swap binary URLs and checksums for local paths (default: false)
    -h, --help                       Show this help message

EXAMPLES:
    $(basename "$0") --change-path true
    $(basename "$0") --remove-duplicate true --change-path true

EOF
    exit 1
}

is_enabled() {
  case "$1" in
    true|TRUE|1|yes|YES|on|ON) return 0 ;;
    *) return 1 ;;
  esac
}

PACKAGE_FILE="$DEFAULT_PACKAGE_FILE"
REMOVE_DUPLICATE="false"
CHANGE_PATH="false"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --package-file)
      [[ $# -lt 2 ]] && { log_error "Missing value for $1"; exit 1; }
      PACKAGE_FILE="$2"
      shift 2
      ;;
    --remove-duplicate)
      [[ $# -lt 2 ]] && { log_error "Missing value for $1"; exit 1; }
      REMOVE_DUPLICATE="$2"
      shift 2
      ;;
    --change-path)
      [[ $# -lt 2 ]] && { log_error "Missing value for $1"; exit 1; }
      CHANGE_PATH="$2"
      shift 2
      ;;
    -h|--help)
      usage
      ;;
    *)
      log_error "Unknown option: $1"
      usage
      ;;
  esac
done

if [[ ! -f "$PACKAGE_FILE" ]]; then
  log_error "Package file not found: $PACKAGE_FILE"
  exit 1
fi

log_info "Preparing package file:"
log_info "  File:             $PACKAGE_FILE"
log_info "  Remove duplicate: $REMOVE_DUPLICATE"
log_info "  Change path:      $CHANGE_PATH"

if is_enabled "$REMOVE_DUPLICATE"; then
  # Remove the SentryObjC-Static product and target, then the binary block left empty.
  sed -i '' '/SentryObjC-Static/d' "$PACKAGE_FILE"
  sed -i '' '/^[[:space:]]*\.binaryTarget($/{N;/\n[[:space:]]*),\{0,1\}$/d;}' "$PACKAGE_FILE"
fi

if is_enabled "$CHANGE_PATH"; then
  # Remove the release download URLs and convert checksums to local paths.
  sed -i '' 's/url: "https:\/\/github\.com\/getsentry\/sentry-cocoa\/releases\/download\/.*"//g' "$PACKAGE_FILE"
  sed -i '' 's/checksum: ".*" \/\/Sentry-Static/path: "Sentry.xcframework.zip"/g' "$PACKAGE_FILE"
  sed -i '' 's/checksum: ".*" \/\/SentryObjC-Static/path: "SentryObjC-Static.xcframework.zip"/g' "$PACKAGE_FILE"

  # Remove the commas orphaned by the deleted URLs.
  sed -i '' '/^[[:space:]]*,$/d' "$PACKAGE_FILE"
fi

begin_group "$PACKAGE_FILE (after prepare-package.sh)"
cat "$PACKAGE_FILE"
end_group
