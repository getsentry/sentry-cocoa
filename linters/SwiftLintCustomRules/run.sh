#!/bin/bash
set -euo pipefail

# Lint the Cocoa SDK with the SwiftLint extra-rules binary.
# Tests live under Tests/ and run via `bazel test //:StandaloneObjCExtensionRuleTests`.
#
# Set SWIFTLINT_CUSTOM_RULES_BINARY to a binary produced by build.sh to skip
# Bazel entirely. CI does this with a cached binary.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
CONFIG="$SCRIPT_DIR/.swiftlint.yml"

if [[ -n "${SWIFTLINT_CUSTOM_RULES_BINARY:-}" ]]; then
    if [[ ! -x "$SWIFTLINT_CUSTOM_RULES_BINARY" ]]; then
        echo "error: SWIFTLINT_CUSTOM_RULES_BINARY is not an executable file: $SWIFTLINT_CUSTOM_RULES_BINARY" >&2
        exit 1
    fi
    swiftlint="$(cd "$(dirname "$SWIFTLINT_CUSTOM_RULES_BINARY")" && pwd)/$(basename "$SWIFTLINT_CUSTOM_RULES_BINARY")"
else
    build_dir="$(mktemp -d)"
    trap 'rm -rf "$build_dir"' EXIT
    swiftlint="$build_dir/swiftlint"
    "$SCRIPT_DIR/build.sh" --output "$swiftlint"
fi

paths=()
if [[ $# -eq 0 ]]; then
    paths+=("$REPO_ROOT/Sources")
else
    for p in "$@"; do
        if [[ "$p" == /* ]]; then
            paths+=("$p")
        else
            paths+=("$REPO_ROOT/$p")
        fi
    done
fi

cd "$SCRIPT_DIR"
"$swiftlint" lint \
    --config "$CONFIG" \
    --strict \
    --quiet \
    "${paths[@]}"
