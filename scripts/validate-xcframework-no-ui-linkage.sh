#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./ci-utils.sh disable=SC1091
source "$SCRIPT_DIR/ci-utils.sh"
# shellcheck source=./xcframework-utils.sh disable=SC1091
source "$SCRIPT_DIR/xcframework-utils.sh"

XCFRAMEWORK_PATH=""

usage() {
    log_info "Usage: $0 -x|--xcframework <path>"
    log_info "  -x, --xcframework <path>    No-UI XCFramework bundle to validate (required)"
    log_info "  -h, --help                  Display this help message"
    exit 1
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -x|--xcframework)
            if [ $# -lt 2 ]; then
                usage
            fi
            XCFRAMEWORK_PATH="$2"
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
info_plist_path="$XCFRAMEWORK_PATH/Info.plist"

validate_library_linkage() {
    local library_identifier="$1"
    local library_path="$2"
    local binary_path=""
    local otool_output=""
    local matches=""

    if ! binary_path="$(binary_path_for_library "$XCFRAMEWORK_PATH" "$library_identifier" "$library_path")"; then
        return 1
    fi

    if [ -L "$binary_path" ]; then
        binary_path="$(readlink -f "$binary_path")"
    fi

    if ! otool_output="$(otool -arch all -L "$binary_path")"; then
        log_error "Could not inspect linkage for $library_identifier: $binary_path"
        return 1
    fi

    matches="$(
        printf "%s\n" "$otool_output" \
            | grep -E '(UIKit\.framework/UIKit|libswiftUIKit\.dylib|/System/Library/Frameworks/AppKit\.framework/Versions/|libswiftAppKit\.dylib)' \
            || true
    )"

    if [ -n "$matches" ]; then
        log_error "$library_identifier links forbidden UI framework(s):"
        printf "%s\n" "$matches" | while IFS= read -r line; do
            log_error "  $line"
        done
        return 1
    fi

    log_info "$library_identifier: no UIKit or AppKit linkage found"
    return 0
}

begin_group "Validate XCFramework has no UIKit/AppKit linkage: $XCFRAMEWORK_PATH"

xcframework_json="$(plutil -convert json -o - "$info_plist_path")"
validation_errors=0
processed_libraries=0

library_records="$(
    printf "%s\n" "$xcframework_json" \
        | jq -r '.AvailableLibraries[] | [.LibraryIdentifier, .LibraryPath] | @tsv'
)" || {
    log_error "Could not parse AvailableLibraries from $info_plist_path"
    end_group
    exit 1
}

while IFS=$'\t' read -r library_identifier library_path; do
    if [ -z "$library_identifier" ]; then
        continue
    fi

    processed_libraries=$((processed_libraries + 1))

    if ! validate_library_linkage "$library_identifier" "$library_path"; then
        validation_errors=$((validation_errors + 1))
    fi
done <<< "$library_records"

if [ "$processed_libraries" -eq 0 ]; then
    log_error "XCFramework Info.plist does not contain any AvailableLibraries entries."
    validation_errors=$((validation_errors + 1))
fi

end_group

if [ "$validation_errors" -ne 0 ]; then
    log_error "XCFramework UIKit/AppKit linkage check failed with $validation_errors error(s)."
    exit 1
fi

log_info "XCFramework UIKit/AppKit linkage check passed."
