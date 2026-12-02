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
echo 'int fixture(void) { return 1; }' > "$work/fixture.c"
xcrun --sdk macosx clang -arch arm64 -arch x86_64 -mmacosx-version-min=12.0 -g -c "$work/fixture.c" -o "$work/fixture.o"
xcrun libtool -static -o "$work/libFixture.a" "$work/fixture.o"

build_fixture() {
    "$SCRIPT_DIR/package-framework-slice.sh" \
        --sdk macosx \
        --framework-name Fixture \
        --version 1.0.0 \
        --static-lib "$work/libFixture.a" \
        --headers "$work/headers" \
        --output-dir "$work" \
        "$@"
}

if build_fixture --archs arm64; then
    log_error 'Packaging succeeded without --product-type'
    exit 1
fi

if build_fixture --product-type dynamic || build_fixture --product-type dynamic --archs '' || build_fixture --product-type dynamic --archs ' '; then
    log_error 'Relinking succeeded without a nonempty --archs list'
    exit 1
fi

if build_fixture --product-type dynamic --archs 'arm64 arm64e'; then
    log_error 'Relinking succeeded despite the archive lacking arm64e'
    exit 1
fi

for mergeable in false true; do
    build_fixture --product-type dynamic --archs arm64 --mergeable "$mergeable"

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

# The relinker must set both rpaths, never force a weak link, and never link a UI
# framework the archive does not use: that would break no-UI variants.
build_fixture --product-type dynamic --archs arm64
binary="$work/framework/Fixture/macosx/Fixture.framework/Fixture"
commands="$(xcrun otool -l "$binary")"
for rpath in @executable_path/Frameworks @loader_path/Frameworks; do
    if ! grep -q "path $rpath " <<< "$commands"; then
        log_error "Missing rpath $rpath"
        exit 1
    fi
done
if grep -q 'cmd LC_LOAD_WEAK_DYLIB' <<< "$commands"; then
    log_error "Relinking weak-linked a dependency: $(xcrun otool -L "$binary")"
    exit 1
fi
for framework in AppKit SwiftUI WebKit; do
    if grep -q "/$framework.framework/" <<< "$commands"; then
        log_error "Linked $framework although the archive does not use it"
        exit 1
    fi
done

# Private headers are optional and land in the versioned macOS layout.
mkdir "$work/private-headers"
echo 'int fixture_private(void);' > "$work/private-headers/Fixture+Private.h"
build_fixture --product-type dynamic --archs arm64 --private-headers "$work/private-headers"
framework="$work/framework/Fixture/macosx/Fixture.framework"
if [[ "$(readlink "$framework/PrivateHeaders")" != Versions/Current/PrivateHeaders ]] \
    || [[ ! -f "$framework/PrivateHeaders/Fixture+Private.h" ]]; then
    log_error "--private-headers did not produce PrivateHeaders/Fixture+Private.h"
    exit 1
fi
build_fixture --product-type dynamic --archs arm64
if [[ -e "$framework/PrivateHeaders" ]]; then
    log_error "PrivateHeaders exists without --private-headers"
    exit 1
fi

# Put the category in its own archive member. Referencing fixture() alone must
# retain it in a static consumer without -ObjC, -all_load or -force_load.
arch="$(uname -m)"
cat > "$work/category.m" <<'EOF'
#import <Foundation/Foundation.h>
@interface NSData (Fixture)
- (BOOL)fixtureCategory;
@end
@implementation NSData (Fixture)
- (BOOL)fixtureCategory { return YES; }
@end
EOF
xcrun --sdk macosx clang -arch "$arch" -mmacosx-version-min=12.0 -c "$work/category.m" -o "$work/category.o"
xcrun lipo "$work/fixture.o" -thin "$arch" -output "$work/native.o"
xcrun libtool -static -o "$work/libFixture.a" "$work/native.o" "$work/category.o"
build_fixture --archs "$arch" --product-type static
cat > "$work/consumer.m" <<'EOF'
#import <Foundation/Foundation.h>
#import <Fixture/Fixture.h>
int main(void) {
    return !(fixture() && [NSData instancesRespondToSelector:NSSelectorFromString(@"fixtureCategory")]);
}
EOF
xcrun --sdk macosx clang -arch "$arch" -F "$work/framework/Fixture/macosx" "$work/consumer.m" \
    -framework Fixture -framework Foundation -o "$work/consumer"
"$work/consumer"
