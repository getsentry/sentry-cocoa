#!/bin/bash
set -euo pipefail

# Build SwiftLint with the extra rules via Bazel and copy the binary to --output.
# CI caches the copied binary so `run.sh` can lint without invoking Bazel.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

OUTPUT=""

usage() {
    echo "Usage: $0 --output <path>"
    echo "  -o, --output <path>    Destination of the SwiftLint extra-rules binary (required)"
    exit 1
}

while [[ $# -gt 0 ]]; do
    case $1 in
        -o|--output) OUTPUT="$2"; shift 2 ;;
        *) usage ;;
    esac
done

if [[ -z "$OUTPUT" ]]; then
    echo "error: --output is required" >&2
    usage
fi

if ! command -v bazel >/dev/null 2>&1; then
    echo "error: bazel (bazelisk) is required. Run 'brew install bazelisk' or 'make init'." >&2
    exit 1
fi

# Resolve the destination before changing into the Bazel workspace.
mkdir -p "$(dirname "$OUTPUT")"
OUTPUT="$(cd "$(dirname "$OUTPUT")" && pwd)/$(basename "$OUTPUT")"

cd "$SCRIPT_DIR"
bazel build @SwiftLint//:swiftlint
built_path="$(bazel cquery --output=files @SwiftLint//:swiftlint 2>/dev/null)"
execution_root="$(bazel info execution_root 2>/dev/null)"

install -m 0755 "$execution_root/$built_path" "$OUTPUT"
echo "SwiftLint extra-rules binary: $OUTPUT ($("$OUTPUT" version))"
