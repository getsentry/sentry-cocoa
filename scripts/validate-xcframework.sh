#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./ci-utils.sh disable=SC1091
source "$SCRIPT_DIR/ci-utils.sh"
# shellcheck source=./xcframework-utils.sh disable=SC1091
source "$SCRIPT_DIR/xcframework-utils.sh"

XCFRAMEWORK_PATH=""
EXPECTED_VERSION=""

usage() {
    log_info "Usage: $0 --xcframework <path> [--expected-version <version>]"
    log_info "  --xcframework <path>          XCFramework bundle to validate (required)"
    log_info "  --expected-version <version>  SDK version to check in Swift interfaces and SentrySDKVersion (default: checkout version, SentrySDKVersion unchecked)"
    exit 1
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --xcframework|--expected-version)
            if [ $# -lt 2 ]; then
                usage
            fi
            if [ "$1" = --xcframework ]; then
                XCFRAMEWORK_PATH="$2"
            else
                EXPECTED_VERSION="$2"
            fi
            shift 2
            ;;
        -h|--help)
            usage
            ;;
        *)
            log_error "Unknown argument: $1"
            usage
            ;;
    esac
done

if [ -z "$XCFRAMEWORK_PATH" ]; then
    log_error "Error: --xcframework is required"
    usage
fi

require_xcframework "$XCFRAMEWORK_PATH"
"$SCRIPT_DIR/validate-xcframework-format.sh" --xcframework "$XCFRAMEWORK_PATH"
"$SCRIPT_DIR/validate-xcframework-architectures.sh" --xcframework "$XCFRAMEWORK_PATH"
"$SCRIPT_DIR/validate-xcframework-symbols.sh" --xcframework "$XCFRAMEWORK_PATH"
info_plist_args=()
if [ -n "$EXPECTED_VERSION" ]; then info_plist_args+=(--expected-version "$EXPECTED_VERSION"); fi
"$SCRIPT_DIR/validate-xcframework-info-plist.sh" --xcframework "$XCFRAMEWORK_PATH" ${info_plist_args[@]+"${info_plist_args[@]}"}
"$SCRIPT_DIR/validate-xcframework-swift-module-version.sh" --xcframework "$XCFRAMEWORK_PATH" --expected-version "$EXPECTED_VERSION"
