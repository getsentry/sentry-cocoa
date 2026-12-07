#!/bin/bash
# Compile and link a macOS Objective-C consumer using only the supplied Sentry binary.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./ci-utils.sh disable=SC1091
source "$SCRIPT_DIR/ci-utils.sh"

if [[ $# -ne 2 || ( "$1" != --xcframework && "$1" != -x ) ]]; then
    log_error "Usage: $0 -x|--xcframework <path to a Sentry XCFramework with a macOS slice>"
    exit 1
fi

frameworks=("$2"/macos-*/Sentry.framework)
if [[ ${#frameworks[@]} -ne 1 || ! -d "${frameworks[0]}" ]]; then
    log_error "Expected one macOS Sentry.framework in $2"
    exit 1
fi
slice="$(cd "$(dirname "${frameworks[0]}")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

log_info "Testing direct Sentry-Swift.h import without Clang modules: $slice"
xcrun --sdk macosx clang -fobjc-arc -fno-modules -F "$slice" \
    -c "$SCRIPT_DIR/../TestApps/XCFramework-Validation/NonModularImport/main.m" -o "$work/main.o"
# Use the Swift driver to supply the Swift runtime at link time for the static framework.
xcrun --sdk macosx swiftc "$work/main.o" -F "$slice" -framework Sentry -framework Foundation \
    -Xlinker -rpath -Xlinker "$slice" -o "$work/consumer"
"$work/consumer"
