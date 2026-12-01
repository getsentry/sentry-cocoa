#!/bin/bash
# Installs clang-format from Homebrew on a Linux CI runner.
#
# Ubuntu's clang-format is older than the version we format with, and there's no small
# official Linux build of an exact LLVM release. Homebrew on Linux ships the same formula
# version as on macOS, which matches what developers install with `make init`.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./ci-utils.sh disable=SC1091
source "$SCRIPT_DIR/ci-utils.sh"

BREW_PREFIX="/home/linuxbrew/.linuxbrew"
VERSION_FILE="$SCRIPT_DIR/.clang-format-version"

usage() {
    log_info "Usage: $0"
    log_info "  -b, --brew-prefix <path>     Homebrew prefix (default: /home/linuxbrew/.linuxbrew)"
    log_info "  -v, --version-file <path>    File with the expected clang-format version (default: scripts/.clang-format-version)"
    exit 1
}

while [[ $# -gt 0 ]]; do
    case $1 in
        -b|--brew-prefix) BREW_PREFIX="$2"; shift 2 ;;
        -v|--version-file) VERSION_FILE="$2"; shift 2 ;;
        *) usage ;;
    esac
done

if [ "$(uname -s)" != "Linux" ]; then
    log_error "This script only supports Linux"
    exit 1
fi

if [ ! -x "$BREW_PREFIX/bin/brew" ]; then
    log_error "Homebrew not found at $BREW_PREFIX"
    exit 1
fi

export HOMEBREW_NO_ENV_HINTS=1
export HOMEBREW_NO_INSTALL_CLEANUP=1
"$BREW_PREFIX/bin/brew" install --quiet clang-format

# The Linux formula is keg-only because it conflicts with llvm, so Homebrew doesn't link it into
# $BREW_PREFIX/bin. Use the formula's own bin directory instead.
CLANG_FORMAT_BIN_DIR="$("$BREW_PREFIX/bin/brew" --prefix clang-format)/bin"
CLANG_FORMAT="$CLANG_FORMAT_BIN_DIR/clang-format"
if [ ! -x "$CLANG_FORMAT" ]; then
    log_error "clang-format not found at $CLANG_FORMAT"
    exit 1
fi

# Homebrew prints "Homebrew clang-format version X"; other builds print "clang-format version X".
case "$("$CLANG_FORMAT" --version)" in
    Homebrew\ *) INSTALLED_VERSION="$("$CLANG_FORMAT" --version | awk '{print $4}')" ;;
    *)           INSTALLED_VERSION="$("$CLANG_FORMAT" --version | awk '{print $3}')" ;;
esac

# CI on macOS also installed the latest Homebrew version, so a newer release only warns until
# the auto-update-tools workflow bumps the recorded version.
EXPECTED_VERSION="$(tr -d '[:space:]' < "$VERSION_FILE")"
if [ "$INSTALLED_VERSION" != "$EXPECTED_VERSION" ]; then
    log_warning "Installed clang-format $INSTALLED_VERSION, but $VERSION_FILE records $EXPECTED_VERSION"
fi

if [ -n "${GITHUB_PATH:-}" ]; then
    echo "$CLANG_FORMAT_BIN_DIR" >> "$GITHUB_PATH"
fi

log_info "Installed clang-format $INSTALLED_VERSION"
