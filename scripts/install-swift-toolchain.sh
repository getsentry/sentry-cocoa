#!/bin/bash
set -euo pipefail

# Installs a swift.org release toolchain for the current user and puts its `swift` first on
# PATH for later GitHub Actions steps. The toolchain still builds against the selected Xcode SDK,
# which lets CI pair a newer Swift compiler with an older Xcode SDK.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./ci-utils.sh disable=SC1091
source "$SCRIPT_DIR/ci-utils.sh"

VERSION=""

usage() {
    log_info "Usage: $0"
    log_info "  -v, --version <version>    swift.org release version, e.g. 6.4 or 6.4.2 (required)"
    exit 1
}

while [[ $# -gt 0 ]]; do
    case $1 in
        -v|--version) VERSION="$2"; shift 2 ;;
        *) usage ;;
    esac
done

if [ -z "$VERSION" ]; then
    log_error "Error: --version is required"
    usage
fi

if [ -z "${GITHUB_PATH:-}" ]; then
    log_error "Error: GITHUB_PATH is not set; this script only runs in GitHub Actions"
    exit 1
fi

RELEASE="swift-$VERSION-RELEASE"
PKG_URL="https://download.swift.org/swift-$VERSION-release/xcode/$RELEASE/$RELEASE-osx.pkg"
PKG_PATH="${RUNNER_TEMP:-$(mktemp -d)}/$RELEASE-osx.pkg"
TOOLCHAIN_BIN="$HOME/Library/Developer/Toolchains/$RELEASE.xctoolchain/usr/bin"

begin_group "Install $RELEASE"
log_info "Downloading $PKG_URL"
curl --fail --silent --show-error --location --retry 3 --output "$PKG_PATH" "$PKG_URL"
pkgutil --check-signature "$PKG_PATH"
installer -pkg "$PKG_PATH" -target CurrentUserHomeDirectory
"$TOOLCHAIN_BIN/swift" --version
end_group

echo "$TOOLCHAIN_BIN" >> "$GITHUB_PATH"
log_info "Added $TOOLCHAIN_BIN to PATH"
