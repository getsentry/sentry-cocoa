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
    log_info "  --expected-version <version>  Full SDK version SentrySDKVersion must equal (default: only require the key)"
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

REQUIRED_KEYS=(
    CFBundleExecutable
    CFBundleIdentifier
    CFBundleInfoDictionaryVersion
    CFBundleName
    CFBundlePackageType
    CFBundleShortVersionString
    CFBundleSupportedPlatforms
    CFBundleVersion
    SentrySDKVersion
)

NONEMPTY_KEYS=(
    CFBundleExecutable
    CFBundleIdentifier
    CFBundleName
    CFBundleShortVersionString
    CFBundleSupportedPlatforms
    CFBundleVersion
)

begin_group "Validate XCFramework Info.plist: $XCFRAMEWORK_PATH"

validation_errors=0
frameworks_checked=0

while IFS= read -r -d '' framework_path; do
    framework_name="$(basename "$framework_path" .framework)"
    info_plist="$framework_path/Info.plist"

    if [ ! -f "$info_plist" ]; then
        versions_plist="$framework_path/Versions/Current/Resources/Info.plist"
        if [ -f "$versions_plist" ]; then
            info_plist="$versions_plist"
        else
            log_error "$framework_name: Info.plist not found"
            validation_errors=$((validation_errors + 1))
            continue
        fi
    fi

    frameworks_checked=$((frameworks_checked + 1))
    plist_json="$(plutil -convert json -o - "$info_plist")"

    # Native macOS and Mac Catalyst frameworks use LSMinimumSystemVersion; all others use MinimumOSVersion
    has_ls="$(printf '%s' "$plist_json" | jq -r '.LSMinimumSystemVersion // empty')"
    if [ -n "$has_ls" ]; then
        os_version_key="LSMinimumSystemVersion"
    else
        os_version_key="MinimumOSVersion"
    fi

    for key in "${REQUIRED_KEYS[@]}" "$os_version_key"; do
        value="$(printf '%s' "$plist_json" | jq -r --arg k "$key" '.[$k] // empty')"
        if [ -z "$value" ]; then
            log_error "$framework_name: missing required key '$key'"
            validation_errors=$((validation_errors + 1))
        fi
    done

    for key in "${NONEMPTY_KEYS[@]}" "$os_version_key"; do
        value="$(printf '%s' "$plist_json" | jq -r --arg k "$key" '.[$k] // empty')"
        if [ -z "$value" ]; then
            continue
        fi
        if [ "$value" = "0.0.0" ]; then
            log_error "$framework_name: key '$key' has invalid value '$value'"
            validation_errors=$((validation_errors + 1))
        fi
    done

    sdk_version="$(printf '%s' "$plist_json" | jq -r '.SentrySDKVersion // empty')"
    if [ -n "$EXPECTED_VERSION" ] && [ -n "$sdk_version" ] && [ "$sdk_version" != "$EXPECTED_VERSION" ]; then
        log_error "$framework_name: SentrySDKVersion is '$sdk_version', expected '$EXPECTED_VERSION'"
        validation_errors=$((validation_errors + 1))
    fi
done < <(find "$XCFRAMEWORK_PATH" -name "*.framework" -type d -print0)

if [ "$frameworks_checked" -eq 0 ]; then
    log_info "No .framework bundles found in $XCFRAMEWORK_PATH (static library xcframework), skipping"
    end_group
    exit 0
fi

end_group

if [ "$validation_errors" -ne 0 ]; then
    log_error "Info.plist validation failed with $validation_errors error(s)."
    exit 1
fi

log_info "Info.plist validation passed ($frameworks_checked framework(s) checked)."
