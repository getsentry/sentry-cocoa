#!/bin/bash
# Installs the SwiftLint release pinned in scripts/.swiftlint-version on a Linux CI runner.
#
# The dynamically linked release binary uses SourceKit from the runner's Swift toolchain.
# Without SourceKit, SwiftLint silently skips rules such as `custom_rules`, so the script
# fails unless a SourceKit-only rule reports a violation.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./ci-utils.sh disable=SC1091
source "$SCRIPT_DIR/ci-utils.sh"

INSTALL_DIR=""
VERSION_FILE="$SCRIPT_DIR/.swiftlint-version"

usage() {
    log_info "Usage: $0"
    log_info "  -i, --install-dir <path>     Directory to install SwiftLint into (required)"
    log_info "  -v, --version-file <path>    File with the SwiftLint version (default: scripts/.swiftlint-version)"
    exit 1
}

while [[ $# -gt 0 ]]; do
    case $1 in
        -i|--install-dir) INSTALL_DIR="$2"; shift 2 ;;
        -v|--version-file) VERSION_FILE="$2"; shift 2 ;;
        *) usage ;;
    esac
done

if [ -z "$INSTALL_DIR" ]; then
    log_error "Error: --install-dir is required"
    usage
fi

if [ "$(uname -s)" != "Linux" ]; then
    log_error "This script only supports Linux"
    exit 1
fi

case "$(uname -m)" in
    x86_64) ARCH="amd64" ;;
    aarch64|arm64) ARCH="arm64" ;;
    *) log_error "Unsupported architecture: $(uname -m)"; exit 1 ;;
esac

VERSION="$(tr -d '[:space:]' < "$VERSION_FILE")"
URL="https://github.com/realm/SwiftLint/releases/download/${VERSION}/swiftlint_linux_${ARCH}.zip"

find_sourcekit_dir() {
    local swift_path
    if ! swift_path="$(command -v swift)"; then
        return 1
    fi
    local toolchain_lib
    toolchain_lib="$(dirname "$(dirname "$(readlink -f "$swift_path")")")/lib"
    for dir in "$toolchain_lib" /usr/lib; do
        if [ -f "$dir/libsourcekitdInProc.so" ]; then
            echo "$dir"
            return 0
        fi
    done
    return 1
}

if ! SOURCEKIT_DIR="$(find_sourcekit_dir)"; then
    log_error "Could not find libsourcekitdInProc.so from a Swift toolchain; SwiftLint needs it for SourceKit rules"
    exit 1
fi

log_info "Installing SwiftLint $VERSION ($ARCH) into $INSTALL_DIR"
mkdir -p "$INSTALL_DIR"
archive="$(mktemp)"
self_test="$(mktemp -d)"
trap 'rm -f "$archive"; rm -rf "$self_test"' EXIT
curl --fail --silent --show-error --location --retry 3 --output "$archive" "$URL"
unzip -o -q "$archive" swiftlint -d "$INSTALL_DIR"
chmod +x "$INSTALL_DIR/swiftlint"

export LINUX_SOURCEKIT_LIB_PATH="$SOURCEKIT_DIR"

INSTALLED_VERSION="$("$INSTALL_DIR/swiftlint" version)"
if [ "$INSTALLED_VERSION" != "$VERSION" ]; then
    log_error "Expected SwiftLint $VERSION, but found $INSTALLED_VERSION"
    exit 1
fi

# `custom_rules` with `match_kinds` needs SourceKit. If SourceKit doesn't load, SwiftLint only
# prints a warning and skips the rule, so check that the rule still reports its violation.
printf 'custom_rules:\n  sourcekit_probe:\n    regex: "sourceKitProbe"\n    match_kinds: [identifier]\nonly_rules: [custom_rules]\n' > "$self_test/.swiftlint.yml"
printf 'let sourceKitProbe = 1\n' > "$self_test/Probe.swift"
if (cd "$self_test" && "$INSTALL_DIR/swiftlint" lint --quiet --no-cache 2>&1) | grep -q "sourcekit_probe"; then
    log_info "SourceKit loaded from $SOURCEKIT_DIR"
else
    log_error "SwiftLint didn't run a SourceKit rule with LINUX_SOURCEKIT_LIB_PATH=$SOURCEKIT_DIR"
    exit 1
fi

if [ -n "${GITHUB_PATH:-}" ]; then
    echo "$INSTALL_DIR" >> "$GITHUB_PATH"
fi
if [ -n "${GITHUB_ENV:-}" ]; then
    echo "LINUX_SOURCEKIT_LIB_PATH=$SOURCEKIT_DIR" >> "$GITHUB_ENV"
fi

log_info "Installed SwiftLint $INSTALLED_VERSION"
