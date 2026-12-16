#!/bin/bash
# Link the shipping Sentry-Static product for every SDK expected by the caller.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./ci-utils.sh disable=SC1091
source "$SCRIPT_DIR/ci-utils.sh"
# shellcheck source=./xcframework-utils.sh disable=SC1091
source "$SCRIPT_DIR/xcframework-utils.sh"

ZIP=""
SDKS=""
usage() {
    log_info "Usage: $0 --zip <path> --sdks <list>"
    log_info "  -z, --zip <path>   Sentry.xcframework.zip to consume (required)"
    log_info "  -s, --sdks <list>  Comma-separated SDK names from the release matrix (required)"
    exit 1
}
while [[ $# -gt 0 ]]; do
    case "$1" in
        -z|--zip) [[ $# -ge 2 ]] || usage; ZIP="$2"; shift 2 ;;
        -s|--sdks) [[ $# -ge 2 ]] || usage; SDKS="$2"; shift 2 ;;
        *) usage ;;
    esac
done
[[ -f "$ZIP" ]] || { log_error "Static framework ZIP not found: $ZIP"; exit 1; }
case "$SDKS" in ''|,*|*,|*,,*) usage ;; esac
IFS=',' read -r -a sdks <<< "$SDKS"

# Preserve the fixture's relative package dependency, but provide only the distribution
# manifest, its C++ linker helper and the downloaded ZIP. Never resolve SDK sources.
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
repo="$SCRIPT_DIR/.."
scheme=SPM-Swift-Static
consumer="$work/TestApps/$scheme"
package="$work/distribution/apple-binaries"
mkdir -p "$consumer" "$package"
cp -R "$repo/TestApps/$scheme/Package.swift" "$repo/TestApps/$scheme/Sources" "$consumer/"
cp -R "$repo/distribution/apple-binaries/Package.swift" "$repo/distribution/apple-binaries/Sources" "$package/"
cp "$ZIP" "$package/Sentry.xcframework.zip"
"$SCRIPT_DIR/prepare-binary-package.sh" --package-file "$package/Package.swift" --remove-duplicate true --change-path true
if ! swift package --package-path "$package" dump-package | jq -e 'any(.targets[]; .name == "Sentry-Static" and .type == "binary" and .path == "Sentry.xcframework.zip")' >/dev/null; then
    log_error 'Sentry-Static must resolve to the downloaded ZIP'
    exit 1
fi

for sdk in "${sdks[@]}"; do
    destination="$(destination_for_sdk "$sdk")"
    begin_group "Link Sentry-Static for $sdk ($destination)"
    if [[ "$sdk" == macosx ]]; then
        # Keep the native SwiftPM host-consumer check. Cross-build the other destinations.
        build=(swift build --package-path "$consumer" --product "$scheme" --configuration release)
    else
        build=(xcodebuild build -workspace "$consumer" -scheme "$scheme" -configuration Release
            -destination "$destination" -derivedDataPath "$work/DerivedData" CODE_SIGNING_ALLOWED=NO)
    fi
    if ! "${build[@]}" >"$work/build.log" 2>&1; then
        tail -n 100 "$work/build.log" >&2
        log_error "Sentry-Static consumer failed to link for $sdk ($destination)"
        exit 1
    fi
    log_info "Linked Sentry-Static for $sdk"
    end_group
done
