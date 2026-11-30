#!/bin/bash
# Exercise the relinker's arguments without building a shipping SDK variant.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./ci-utils.sh disable=SC1091
source "$SCRIPT_DIR/ci-utils.sh"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir "$work/headers"
echo 'int fixture(void);' > "$work/headers/Fixture.h"
# The hidden function is unreachable, so its string survives only without dead-stripping.
cat > "$work/fixture.c" <<'EOF'
int fixture(void) { return 1; }
__attribute__((visibility("hidden"))) const char *fixture_dead(void) { return "fixture-dead-strip-marker"; }
EOF
xcrun --sdk macosx clang -arch arm64 -arch x86_64 -mmacosx-version-min=12.0 -g -c "$work/fixture.c" -o "$work/fixture.o"
xcrun libtool -static -o "$work/libFixture.a" "$work/fixture.o"

build_fixture() {
    "$SCRIPT_DIR/build-dynamic-framework.sh" \
        --sdk macosx \
        --framework-name Fixture \
        --version 1.0.0 \
        --static-lib "$work/libFixture.a" \
        --headers "$work/headers" \
        --output-dir "$work" \
        "$@"
}

if build_fixture || build_fixture --archs '' || build_fixture --archs ' '; then
    log_error 'Relinking succeeded without a nonempty --archs list'
    exit 1
fi

if build_fixture --archs 'arm64 arm64e'; then
    log_error 'Relinking succeeded despite the archive lacking arm64e'
    exit 1
fi

for mergeable in false true; do
    build_fixture --archs arm64 --mergeable "$mergeable"

    binary="$work/framework/Fixture/macosx/Fixture.framework/Fixture"
    archs="$(xcrun lipo -archs "$binary")"
    if [[ "$archs" != arm64 ]]; then
        log_error "--archs arm64 produced [$archs]"
        exit 1
    fi
    commands="$(xcrun otool -l "$binary")"
    has_metadata=false
    if grep -q 'cmd LC_ATOM_INFO' <<< "$commands"; then has_metadata=true; fi
    if [[ "$has_metadata" != "$mergeable" ]]; then
        log_error "--mergeable $mergeable produced LC_ATOM_INFO=$has_metadata"
        exit 1
    fi
done

# The relinker must keep the link inputs of the Xcode project: both rpaths, no forced
# weak links, only the explicit frameworks for the platform, and Xcode's dead-stripping.
check_link_inputs() {
    local sdk="$1" binary="$2" expect_system_configuration="$3" expect_dead_strip="$4"
    local commands libraries rpath framework has_framework=false dead_stripped=true
    commands="$(xcrun otool -l "$binary")"
    libraries="$(xcrun otool -L "$binary")"
    for rpath in @executable_path/Frameworks @loader_path/Frameworks; do
        if ! grep -q "path $rpath " <<< "$commands"; then
            log_error "$sdk: missing rpath $rpath"
            exit 1
        fi
    done
    if grep -q 'cmd LC_LOAD_WEAK_DYLIB' <<< "$commands"; then
        log_error "$sdk: relinking weak-linked a dependency: $libraries"
        exit 1
    fi
    for framework in Foundation CoreData; do
        if ! grep -q "/$framework.framework/" <<< "$libraries"; then
            log_error "$sdk: missing required framework $framework"
            exit 1
        fi
    done
    if grep -q '/SystemConfiguration.framework/' <<< "$libraries"; then has_framework=true; fi
    if [[ "$has_framework" != "$expect_system_configuration" ]]; then
        log_error "$sdk: linked SystemConfiguration=$has_framework, expected $expect_system_configuration"
        exit 1
    fi
    # The fixture uses no UI framework, so linking one would break no-UI variants.
    for framework in AppKit UIKit SwiftUI WebKit; do
        if grep -q "/$framework.framework/" <<< "$libraries"; then
            log_error "$sdk: linked $framework although the archive does not use it"
            exit 1
        fi
    done
    if grep -q fixture-dead-strip-marker "$binary"; then dead_stripped=false; fi
    if [[ "$dead_stripped" != "$expect_dead_strip" ]]; then
        log_error "$sdk: dead-stripped=$dead_stripped, expected $expect_dead_strip"
        exit 1
    fi
}

build_fixture --archs arm64
check_link_inputs macosx "$work/framework/Fixture/macosx/Fixture.framework/Fixture" true false

# Other platforms dead-strip, and watchOS and visionOS do not link SystemConfiguration.
check_platform() {
    local sdk="$1" target="$2" expect_system_configuration="$3"
    local dir="$work/$sdk"
    if ! xcrun --sdk "$sdk" --show-sdk-path >/dev/null 2>&1; then
        log_warning "Skipping $sdk: SDK is not installed"
        return
    fi
    mkdir "$dir"
    xcrun --sdk "$sdk" clang -target "$target" -g -c "$work/fixture.c" -o "$dir/fixture.o"
    xcrun libtool -static -o "$dir/libFixture.a" "$dir/fixture.o"
    "$SCRIPT_DIR/build-dynamic-framework.sh" \
        --sdk "$sdk" \
        --framework-name Fixture \
        --version 1.0.0 \
        --static-lib "$dir/libFixture.a" \
        --headers "$work/headers" \
        --output-dir "$dir" \
        --archs arm64
    check_link_inputs "$sdk" "$dir/framework/Fixture/$sdk/Fixture.framework/Fixture" "$expect_system_configuration" true
}
check_platform iphonesimulator arm64-apple-ios15.0-simulator true
check_platform watchsimulator arm64-apple-watchos9.0-simulator false
check_platform xrsimulator arm64-apple-xros1.0-simulator false

# Private headers are optional and land in the versioned macOS layout.
mkdir "$work/private-headers"
echo 'int fixture_private(void);' > "$work/private-headers/Fixture+Private.h"
build_fixture --archs arm64 --private-headers "$work/private-headers"
framework="$work/framework/Fixture/macosx/Fixture.framework"
if [[ "$(readlink "$framework/PrivateHeaders")" != Versions/Current/PrivateHeaders ]] \
    || [[ ! -f "$framework/PrivateHeaders/Fixture+Private.h" ]]; then
    log_error "--private-headers did not produce PrivateHeaders/Fixture+Private.h"
    exit 1
fi
build_fixture --archs arm64
if [[ -e "$framework/PrivateHeaders" ]]; then
    log_error "PrivateHeaders exists without --private-headers"
    exit 1
fi
