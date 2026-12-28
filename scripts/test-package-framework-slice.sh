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

fixture_version=1.0.0
build_fixture() {
    "$SCRIPT_DIR/package-framework-slice.sh" \
        --sdk macosx \
        --framework-name Fixture \
        --version "$fixture_version" \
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

framework="$work/framework/Fixture/macosx/Fixture.framework"

# Device metadata is part of the framework's Info.plist on iOS, and absent on macOS.
device_metadata() {
    plutil -convert json -o - "$1" | jq -c '[.UIDeviceFamily, .UIRequiredDeviceCapabilities]'
}
xcrun --sdk iphoneos clang -target arm64-apple-ios15.0 -g -c "$work/fixture.c" -o "$work/fixture-ios.o"
xcrun libtool -static -o "$work/libFixture-ios.a" "$work/fixture-ios.o"
"$SCRIPT_DIR/package-framework-slice.sh" \
    --product-type dynamic \
    --sdk iphoneos \
    --framework-name Fixture \
    --version 1.0.0 \
    --static-lib "$work/libFixture-ios.a" \
    --headers "$work/headers" \
    --output-dir "$work" \
    --archs arm64
ios_metadata="$(device_metadata "$work/framework/Fixture/iphoneos/Fixture.framework/Info.plist")"
macos_metadata="$(device_metadata "$framework/Resources/Info.plist")"
if [[ "$ios_metadata" != '[[1,2],["arm64"]]' || "$macos_metadata" != '[null,null]' ]]; then
    log_error "Device metadata is $ios_metadata on iphoneos and $macos_metadata on macosx"
    exit 1
fi

xcode_build="$(xcodebuild -version | awk '/^Build version / {print $3}')"
for sdk in iphoneos macosx; do
    plist="$work/framework/Fixture/$sdk/Fixture.framework/Info.plist"
    if [[ "$sdk" == macosx ]]; then plist="$framework/Resources/Info.plist"; fi
    sdk_version="$(xcrun --sdk "$sdk" --show-sdk-version)"
    sdk_build="$(xcrun --sdk "$sdk" --show-sdk-build-version)"
    platform_version="$(xcrun --sdk "$sdk" --show-sdk-platform-version)"
    if ! plutil -convert json -o - "$plist" | jq -e \
        --arg sdk "$sdk" --arg sdk_name "$sdk$sdk_version" --arg sdk_build "$sdk_build" \
        --arg platform_version "$platform_version" --arg xcode_build "$xcode_build" '
        .DTPlatformName == $sdk and .DTPlatformVersion == $platform_version and
        (.DTPlatformBuild | type == "string" and length > 0) and
        .DTSDKName == $sdk_name and .DTSDKBuild == $sdk_build and
        (.DTXcode | test("^[0-9]+$")) and .DTXcodeBuild == $xcode_build and
        .DTCompiler == "com.apple.compilers.llvm.clang.1_0" and
        (has("BuildMachineOSBuild") | not)' > /dev/null; then
        log_error "Incorrect toolchain metadata in $plist"
        exit 1
    fi
done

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
# Without --sdk-version, the full version is the one given.
build_fixture --archs "$arch" --product-type dynamic
actual="$(plutil -extract SentrySDKVersion raw "$framework/Resources/Info.plist")"
if [[ "$actual" != "$fixture_version" ]]; then
    log_error "SentrySDKVersion defaults to '$actual', expected '$fixture_version'"
    exit 1
fi
fixture_version=1.2.3+abc123
# The bundle version keys drop the pre-release, so only SentrySDKVersion can tell an rc from its release.
fixture_sdk_version=1.2.3-rc.1+abc123
for linkage in dynamic static; do
    build_fixture --archs "$arch" --product-type "$linkage" --preserve-version --sdk-version "$fixture_sdk_version"
    actual="$(plutil -extract SentrySDKVersion raw "$framework/Resources/Info.plist")"
    if [[ "$actual" != "$fixture_sdk_version" ]]; then
        log_error "$linkage: SentrySDKVersion is '$actual', expected '$fixture_sdk_version'"
        exit 1
    fi
    for key in CFBundleVersion CFBundleShortVersionString; do
        actual="$(plutil -extract "$key" raw "$framework/Resources/Info.plist")"
        if [[ "$actual" != "$fixture_version" ]]; then
            log_error "$linkage: $key is '$actual', expected '$fixture_version'"
            exit 1
        fi
    done
done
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

# A validator running in a fresh checkout must check the release input, not the checkout's version.
xcframework="$work/Fixture.xcframework"
xcodebuild -create-xcframework -framework "$framework" -output "$xcframework"
module="$xcframework/macos-$arch/Fixture.framework/Modules/Fixture.swiftmodule"
mkdir -p "$module"
printf '// swift-module-flags: -module-name Fixture -user-module-version 1.2.3\n' > "$module/$arch-apple-macos.swiftinterface"
"$SCRIPT_DIR/validate-xcframework.sh" --xcframework "$xcframework" --expected-version "$fixture_sdk_version"
for wrong_version in 1.2.4 1.2.3 1.2.3-rc.2+abc123; do
    if "$SCRIPT_DIR/validate-xcframework.sh" --xcframework "$xcframework" --expected-version "$wrong_version"; then
        log_error "Validation accepted the wrong release version $wrong_version"
        exit 1
    fi
done
plutil -remove SentrySDKVersion "$xcframework/macos-$arch/Fixture.framework/Resources/Info.plist"
if "$SCRIPT_DIR/validate-xcframework-info-plist.sh" --xcframework "$xcframework"; then
    log_error 'Validation accepted a framework without SentrySDKVersion'
    exit 1
fi
plutil -insert SentrySDKVersion -string "$fixture_sdk_version" "$xcframework/macos-$arch/Fixture.framework/Resources/Info.plist"
"$SCRIPT_DIR/validate-xcframework-info-plist.sh" --xcframework "$xcframework"

# A header with extended attributes must not acquire a second ._*.h in the module.
xattr -w com.example.fixture value "$xcframework/macos-$arch/Fixture.framework/Headers/Fixture.h"
"$SCRIPT_DIR/compress-xcframework.sh" --xcframework "$xcframework"
entries="$(unzip -Z1 "$xcframework.zip")"
if grep -Eq '^Fixture\.xcframework/.*/Headers/\._' <<< "$entries"; then
    log_error 'Static ZIP exposes AppleDouble metadata as public headers'
    exit 1
fi

# Swift consumers need a documentation sidecar for each public interface, not for SPI.
archive="$work/Sentry.xcarchive"
module="$archive/Products/Swift/Sentry.swiftmodule"
mkdir -p "$module"
touch "$archive/Products/Swift/Sentry-Swift.h"
for triple in arm64-apple-macos x86_64-apple-macos; do
    printf '// swift-module-flags: -module-name Sentry\n' > "$module/$triple.swiftinterface"
    cp "$module/$triple.swiftinterface" "$module/$triple.private.swiftinterface"
    printf 'Documentation for %s\n' "$triple" > "$module/$triple.swiftdoc"
done
prepare_sentry() {
    "$SCRIPT_DIR/prepare-sentry-framework-inputs.sh" --product-type "$1" \
        --swift-archive "$archive" --output-dir "$work/prepared-$1"
}
for linkage in static dynamic; do
    prepare_sentry "$linkage"
    for doc in "$module"/*.swiftdoc; do
        cmp "$doc" "$work/prepared-$linkage/Modules/Sentry.swiftmodule/${doc##*/}"
    done
done
rm "$module/arm64-apple-macos.swiftdoc"
for linkage in static dynamic; do
    if prepare_sentry "$linkage"; then
        log_error "$linkage preparation accepted a public interface without its documentation"
        exit 1
    fi
done
