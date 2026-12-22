#!/bin/bash
# Exercise the real static-library packager with tiny Mach-O archive products.
# xcodebuild supplies fixtures; nm and strip use real tools except for injected faults.
# Compilation, linking, libtool and lipo are real.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=ci-utils.sh disable=SC1091
source "$SCRIPT_DIR/ci-utils.sh"
WORK_DIR=""

usage() {
    log_info "Usage: $0 [-w|--work-dir PATH]"
    log_info "  -w, --work-dir PATH    Retain fixtures and logs in a new directory (optional)"
    exit 1
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -w|--work-dir) [ $# -ge 2 ] || usage; WORK_DIR="$2"; shift 2 ;;
        -h|--help) usage ;;
        *) usage ;;
    esac
done

if [ -n "$WORK_DIR" ]; then
    if [ -e "$WORK_DIR" ]; then log_error "Work directory already exists: $WORK_DIR"; exit 1; fi
    mkdir -p "$WORK_DIR"
    WORK_DIR="$(cd "$WORK_DIR" && pwd)"
else
    WORK_DIR="$(mktemp -d)"
    trap 'rm -rf "$WORK_DIR"' EXIT
fi

log_info "Evidence: $WORK_DIR"
mkdir -p "$WORK_DIR/tools" "$WORK_DIR/package" "$WORK_DIR/objects"

printf '// Fixture package, archive invocation is stubbed.\n' > "$WORK_DIR/package/Package.swift"
mkdir -p "$WORK_DIR/package/Sources/Configuration"
printf 'MARKETING_VERSION = 9.33.0\n' > "$WORK_DIR/package/Sources/Configuration/Versioning.xcconfig"
# Model a generated *_vers.o: data-only arm64_32 objects retain OSO records after strip -S.
printf 'const double target_marker = 9.35;\n' > "$WORK_DIR/target.c"
printf 'int dependency_marker(void) { return 1; }\n' > "$WORK_DIR/dependency.c"

cat > "$WORK_DIR/tools/xcodebuild" <<'SH'
#!/bin/bash
set -euo pipefail
[ "${1:-}" = -list ] && exit 0
[ "${1:-}" = archive ] || exit 1
printf '%s\n' "$@" > "$ARCHIVE_ARGS"
while [[ $# -gt 0 ]]; do
    if [ "$1" = -scheme ]; then
        [ "$2" = "$EXPECTED_SCHEME" ] || exit 1
        echo 'Using precompiled fixture archive products.'
        exit "${ARCHIVE_STATUS:-0}"
    fi
    shift
done
exit 1
SH
cat > "$WORK_DIR/tools/nm" <<'SH'
#!/bin/bash
set -euo pipefail
case "$PACKAGING_FAULT" in
    nm-error) echo 'injected nm failure' >&2; exit 42 ;;
    nm-partial-error) "$REAL_NM" "$@"; echo 'injected nm failure' >&2; exit 42 ;;
    nm-verification-error)
        if [[ "${!#}" = *.a ]]; then echo 'injected nm failure' >&2; exit 42; fi ;;
esac
exec "$REAL_NM" "$@"
SH
cat > "$WORK_DIR/tools/strip" <<'SH'
#!/bin/bash
set -euo pipefail
case "$PACKAGING_FAULT" in
    strip-error) echo 'injected strip failure' >&2; exit 42 ;;
    strip-noop) exit 0 ;;
esac
exec "$REAL_STRIP" "$@"
SH
chmod +x "$WORK_DIR/tools/"*
real_nm="$(xcrun --find nm)"
real_strip="$(xcrun --find strip)"

sysroot="$(xcrun --sdk watchos --show-sdk-path)"
for arch in arm64 arm64_32; do
    for fixture in target dependency; do
        xcrun --sdk watchos clang -target "$arch-apple-watchos9.0" -isysroot "$sysroot" \
            -g -c "$WORK_DIR/$fixture.c" -o "$WORK_DIR/objects/$fixture-$arch-source.o"
        xcrun --sdk watchos clang -target "$arch-apple-watchos9.0" -isysroot "$sysroot" \
            -r -nostdlib "$WORK_DIR/objects/$fixture-$arch-source.o" -o "$WORK_DIR/objects/$fixture-$arch.o"
    done
done

xcrun --sdk watchos clang -target armv7k-apple-watchos5.0 -isysroot "$sysroot" \
    -c "$WORK_DIR/dependency.c" -o "$WORK_DIR/objects/dependency-armv7k.o"
xcrun lipo -create "$WORK_DIR/objects/target-arm64.o" "$WORK_DIR/objects/target-arm64_32.o" \
    -output "$WORK_DIR/objects/target.o"
xcrun lipo -create "$WORK_DIR/objects/dependency-arm64.o" "$WORK_DIR/objects/dependency-arm64_32.o" \
    -output "$WORK_DIR/objects/dependency-matching.o"
xcrun lipo -create "$WORK_DIR/objects/dependency-matching.o" "$WORK_DIR/objects/dependency-armv7k.o" \
    -output "$WORK_DIR/objects/dependency-extra.o"

# Arguments:
#   name: case directory; missing-*target cases omit the architecture target.
#   dependency: compiled dependency object.
#   expected_error: required log substring on failure; empty means success.
#   target_object: fixture defining the required architecture set.
#   scheme: archived scheme and output library name.
#   architecture_target: target name used for the archived <target>.o file.
#   remaining arguments: additional options for build-static-library.sh.
#   PACKAGING_FAULT: optional nm/strip fault injection; other cases use the real tools.
run_case() {
    local name="$1" dependency="$2" expected_error="$3"
    local target_object="$4" scheme="$5" architecture_target="$6" fault="${PACKAGING_FAULT:-}"
    shift 6
    local root="$WORK_DIR/$name"
    local products="$root/archive/$scheme/watchos.xcarchive/Products/Objects"

    mkdir -p "$products"
    if [[ "$name" != missing-*target ]]; then
        cp "$target_object" "$products/$architecture_target.o"
    fi
    cp "$dependency" "$products/Dependency.o"

    local build_products="$root/DerivedData/Build/Intermediates.noindex/ArchiveIntermediates/$scheme/BuildProductsPath"
    local configuration
    for configuration in Release-watchos Debug-watchos Release-iphoneos; do
        mkdir -p "$build_products/$configuration/Fixture.swiftmodule" "$build_products/$configuration/Fixture.bundle"
        touch "$build_products/$configuration/Fixture.swiftmodule/$configuration"
        touch "$build_products/$configuration/Fixture.bundle/$configuration"
    done

    if [ -n "$expected_error" ]; then
        # A failed rebuild must not leave a previous distributable looking current.
        mkdir -p "$root/lib/$scheme/watchos"
        printf 'stale library\n' > "$root/lib/$scheme/watchos/lib$scheme.a"
    fi

    local status=0
    PATH="$WORK_DIR/tools:$PATH" EXPECTED_SCHEME="$scheme" PACKAGING_FAULT="$fault" ARCHIVE_ARGS="$root/archive.args" \
        REAL_NM="$real_nm" REAL_STRIP="$real_strip" "$SCRIPT_DIR/build-static-library.sh" \
        --sdk watchos \
        --output-dir "$root" \
        --package-path "$WORK_DIR/package" \
        --configuration Release \
        --scheme "$scheme" \
        --architecture-target "$architecture_target" \
        "$@" > "$root/build.log" 2>&1 || status=$?
    printf '%s\n' "$status" > "$root/build.exit-status"

    if [ -n "$expected_error" ]; then
        if [ "$status" -eq 0 ] || ! grep -Fq "$expected_error" "$root/build.log"; then
            log_error "$name: expected '$expected_error'; see $root/build.log"
            exit 1
        fi
        if [ -e "$root/lib/$scheme/watchos/lib$scheme.a" ]; then
            log_error "$name: failed packaging left a distributable library"
            exit 1
        fi
        if [ -z "$fault" ] && [ -e "$root/lib/$scheme/watchos/lib$scheme-Debug.a" ]; then
            log_error "$name: invalid archive inputs produced a debug library"
            exit 1
        fi
    else
        if [ "$status" -ne 0 ]; then log_error "$name: packaging failed; see $root/build.log"; exit 1; fi
        local artifact
        for artifact in Swift/Fixture.swiftmodule Resources/Fixture.bundle; do
            local archived="$root/archive/$scheme/watchos.xcarchive/Products/$artifact"
            if [ ! -f "$archived/Release-watchos" ] || \
                [ -e "$archived/Debug-watchos" ] || [ -e "$archived/Release-iphoneos" ]; then
                log_error "$name: $artifact must contain only the selected configuration and platform"
                exit 1
            fi
        done
        local expected_archs
        expected_archs="$(xcrun lipo -archs "$target_object")"
        local expected_arch_array=()
        read -r -a expected_arch_array <<< "$expected_archs"

        for library in "lib$scheme.a" "lib$scheme-Debug.a"; do
            local binary="$root/lib/$scheme/watchos/$library"
            local archs
            archs="$(xcrun lipo -archs "$binary")"

            if [ "$(printf '%s\n' "$archs" | tr ' ' '\n' | sort)" != \
                "$(printf '%s\n' "$expected_archs" | tr ' ' '\n' | sort)" ]; then
                log_error "$name: $library has unexpected architectures: $archs"
                exit 1
            fi

            for arch in "${expected_arch_array[@]}"; do
                local symbols
                symbols="$(nm -arch "$arch" -gUj "$binary")"
                if ! grep -Fxq '_target_marker' <<< "$symbols" || \
                    ! grep -Fxq '_dependency_marker' <<< "$symbols"; then
                    log_error "$name: $library lost target or dependency content for $arch"
                    exit 1
                fi
                symbols="$(nm -arch "$arch" -ap "$binary")"
                if [ "$library" = "lib$scheme.a" ]; then
                    if grep ' OSO ' <<< "$symbols" > /dev/null; then
                        log_error "$name: $library retained debug maps ($arch)"
                        exit 1
                    fi
                elif ! grep ' OSO ' <<< "$symbols" > /dev/null; then
                    log_error "$name: $library lost debug maps ($arch)"
                    exit 1
                fi
            done
        done
    fi
    log_info "PASS $name"
}

# Ignore the dependency's extra armv7k slice: distribute only the target's
# arm64 and arm64_32 architectures.
run_case \
    extra-dependency-architecture \
    "$WORK_DIR/objects/dependency-extra.o" \
    '' \
    "$WORK_DIR/objects/target.o" \
    SentryObjC \
    SentryObjCCompat

# Preserve both architectures and both objects' symbols when their slices match.
# The requested order need not match lipo's output.
run_case \
    matching-architectures \
    "$WORK_DIR/objects/dependency-matching.o" \
    '' \
    "$WORK_DIR/objects/target.o" \
    SentryObjC \
    SentryObjCCompat \
    --archs 'arm64_32 arm64'

# Removing debug maps must not remove the platform and deployment target from either object.
archive="$WORK_DIR/matching-architectures/lib/SentryObjC/watchos/libSentryObjC.a"
version_commands="$(xcrun otool -arch arm64_32 -l "$archive")"
if ! awk '$1 == "cmd" { build = ($2 == "LC_BUILD_VERSION"); watch = 0 }
    build && $1 == "platform" { watch = ($2 == 4) }
    build && watch && $1 == "minos" && $2 == "9.0" { count++ }
    END { exit count != 2 }' <<< "$version_commands"; then
    log_error 'Expected both arm64_32 objects to retain their watchOS 9.0 deployment target'
    exit 1
fi

# Archive the fixture as a Swift package; it deliberately has no .xcodeproj.
for setting in '-workspace' "$WORK_DIR/package" 'ARCHS=arm64_32 arm64' 'ONLY_ACTIVE_ARCH=NO'; do
    if ! grep -Fxq -- "$setting" "$WORK_DIR/matching-architectures/archive.args"; then
        log_error "xcodebuild archive did not receive '$setting'"
        exit 1
    fi
done

# The archive succeeded but its target contains only one of the requested slices.
run_case \
    requested-architecture-missing \
    "$WORK_DIR/objects/dependency-matching.o" \
    'requested [arm64_32 arm64], but SentryObjCCompat contains [arm64]' \
    "$WORK_DIR/objects/target-arm64.o" \
    SentryObjC \
    SentryObjCCompat \
    --archs 'arm64_32 arm64'

# An arm64-only target must produce an arm64-only library even when its
# dependency also contains arm64_32 and armv7k.
run_case \
    single-target-architecture \
    "$WORK_DIR/objects/dependency-extra.o" \
    '' \
    "$WORK_DIR/objects/target-arm64.o" \
    SentryObjC \
    SentryObjCCompat

# For v9, archive SentrySPM but derive its architectures from SentrySwift,
# excluding the dependency's legacy armv7k slice.
run_case \
    spm-v9 \
    "$WORK_DIR/objects/dependency-extra.o" \
    '' \
    "$WORK_DIR/objects/target.o" \
    SentrySPM \
    SentrySwift

# For v10, use Sentry for both the scheme and architecture target,
# retaining only the target's arm64 slice.
run_case \
    spm-v10 \
    "$WORK_DIR/objects/dependency-extra.o" \
    '' \
    "$WORK_DIR/objects/target-arm64.o" \
    Sentry \
    Sentry \
    --swift-optimization-level -Osize

if ! grep -Fxq 'ENABLE_NS_ASSERTIONS=NO' "$WORK_DIR/spm-v10/archive.args"; then
    log_error 'The release archive must disable Objective-C assertions'
    exit 1
fi

if ! grep -Fxq 'SWIFT_OPTIMIZATION_LEVEL=-Osize' "$WORK_DIR/spm-v10/archive.args" || \
    grep -q '^SWIFT_OPTIMIZATION_LEVEL=' "$WORK_DIR/spm-v9/archive.args"; then
    log_error 'Only archives requesting size optimization should override the SwiftPM default'
    exit 1
fi

# Reject a dependency missing arm64_32 instead of silently dropping a
# required target architecture.
run_case \
    missing-required-architecture \
    "$WORK_DIR/objects/dependency-arm64.o" \
    'Missing required SentryObjCCompat architecture' \
    "$WORK_DIR/objects/target.o" \
    SentryObjC \
    SentryObjCCompat

# Reject an archive without SentryObjCCompat.o instead of inferring its
# supported architectures from dependencies.
run_case \
    missing-architecture-target \
    "$WORK_DIR/objects/dependency-matching.o" \
    'Expected one archived SentryObjCCompat.o' \
    "$WORK_DIR/objects/target.o" \
    SentryObjC \
    SentryObjCCompat

# Apply the missing-slice check to SentrySwift too: its dependency lacks
# required arm64_32, so neither output library may be produced.
run_case \
    missing-spm-architecture \
    "$WORK_DIR/objects/dependency-arm64.o" \
    'Missing required SentrySwift architecture' \
    "$WORK_DIR/objects/target.o" \
    SentrySPM \
    SentrySwift

# Reject a missing SentrySwift.o even though the SentrySPM archive command
# succeeds and its dependency has both expected architectures.
run_case \
    missing-spm-target \
    "$WORK_DIR/objects/dependency-matching.o" \
    'Expected one archived SentrySwift.o' \
    "$WORK_DIR/objects/target.o" \
    SentrySPM \
    SentrySwift

# Inspection failures (including partial output), ineffective stripping, and failed
# verification must all fail closed and remove an earlier distributable.
for fault in nm-error nm-partial-error nm-verification-error strip-error strip-noop; do
    case "$fault" in
        nm-*) expected_error='injected nm failure' ;;
        strip-error) expected_error='injected strip failure' ;;
        strip-noop) expected_error='Static library still contains debug-map references' ;;
    esac
    PACKAGING_FAULT="$fault" run_case \
        "$fault" \
        "$WORK_DIR/objects/dependency-extra.o" \
        "$expected_error" \
        "$WORK_DIR/objects/target-arm64.o" \
        SentrySPM \
        SentrySwift
done

# MACH_O_TYPE=staticlib still installs <target>.o, but each slice must be an
# archive. Include a separate category with no exported symbol, like the SDK's.
cat > "$WORK_DIR/category.m" <<'EOF'
@interface Fixture @end
@interface Fixture (Extra)
- (void)extra;
@end
@implementation Fixture (Extra)
- (void)extra {}
@end
EOF
for arch in arm64 arm64_32; do
    xcrun --sdk watchos clang -target "$arch-apple-watchos9.0" -isysroot "$sysroot" \
        -g -c "$WORK_DIR/category.m" -o "$WORK_DIR/objects/category-$arch.o"
    xcrun libtool -static -no_warning_for_no_symbols -o "$WORK_DIR/target-$arch.a" \
        "$WORK_DIR/objects/target-$arch-source.o" "$WORK_DIR/objects/category-$arch.o"
done
xcrun lipo -create "$WORK_DIR/target-arm64.a" "$WORK_DIR/target-arm64_32.a" -output "$WORK_DIR/target.a"
xcrun libtool -static -o "$WORK_DIR/dependency.a" "$WORK_DIR/objects/dependency-extra.o"
run_case individual "$WORK_DIR/dependency.a" '' "$WORK_DIR/target.a" Sentry Sentry --preserve-objects
run_case individual-thin "$WORK_DIR/dependency.a" '' "$WORK_DIR/target-arm64.a" Sentry Sentry --preserve-objects
for setting in MACH_O_TYPE=staticlib GCC_GENERATE_DEBUGGING_SYMBOLS=NO \
    "GCC_PREPROCESSOR_DEFINITIONS=\$(inherited) SENTRY_STATIC_XCFRAMEWORK=1"; do
    if ! grep -Fxq "$setting" "$WORK_DIR/individual/archive.args" || \
        grep -Fxq "$setting" "$WORK_DIR/spm-v10/archive.args"; then
        log_error "Only --preserve-objects may set $setting"
        exit 1
    fi
done

# The compiler can raise the minimum OS for newer architectures (e.g. arm64).
build_versions() {
    xcrun otool -arch "$arch" -l "$@" | awk '
        $1 == "cmd" { build = ($2 == "LC_BUILD_VERSION") }
        build && $1 == "platform" { platform = $2 }
        build && $1 == "minos" { print platform, $2 }' | sort
}

archive="$WORK_DIR/individual/lib/Sentry/watchos/libSentry.a"
for arch in arm64 arm64_32; do
    xcrun lipo "$archive" -thin "$arch" -output "$WORK_DIR/$arch.a"
    members="$(xcrun ar -t "$WORK_DIR/$arch.a")"
    for member in "target-$arch-source.o" "category-$arch.o" dependency-extra.o; do
        if ! grep -Fxq "$member" <<< "$members"; then
            log_error "Missing $member from flattened $arch archive: $members"
            exit 1
        fi
    done
    expected="$(build_versions "$WORK_DIR/target-$arch.a" "$WORK_DIR/dependency.a")"
    actual="$(build_versions "$WORK_DIR/$arch.a")"
    if [[ -z "$expected" || "$actual" != "$expected" ]]; then
        log_error "Lost watchOS build versions in $arch archive"
        exit 1
    fi
done

run_case not-archive "$WORK_DIR/objects/dependency-matching.o" 'Expected a static archive' \
    "$WORK_DIR/target.a" Sentry Sentry --preserve-objects
run_case incomplete-archive "$WORK_DIR/target-arm64.a" 'Missing required Sentry architecture' \
    "$WORK_DIR/target.a" Sentry Sentry --preserve-objects
for fault in nm-partial-error strip-error strip-noop; do
    case "$fault" in
        nm-partial-error) expected_error='injected nm failure' ;;
        strip-error) expected_error='injected strip failure' ;;
        strip-noop) expected_error='Static library still contains debug-map references' ;;
    esac
    PACKAGING_FAULT="$fault" run_case "individual-$fault" "$WORK_DIR/dependency.a" \
        "$expected_error" "$WORK_DIR/target.a" Sentry Sentry --preserve-objects
done

# Real staticlib inputs contain embedded DWARF instead of OSO debug maps.
xcrun libtool -static -o "$WORK_DIR/raw.a" "$WORK_DIR/objects/dependency-arm64-source.o"
PACKAGING_FAULT=strip-noop run_case individual-dwarf "$WORK_DIR/raw.a" \
    'Static library still contains DWARF' "$WORK_DIR/target-arm64.a" Sentry Sentry --preserve-objects

# Capture the real producer's archive settings without compiling each SDK variant.
for variant in Sentry Sentry-Dynamic Sentry-Dynamic-WithARM64e; do
    status=0
    PATH="$WORK_DIR/tools:$PATH" EXPECTED_SCHEME=Sentry ARCHIVE_STATUS=42 ARCHIVE_ARGS="$WORK_DIR/$variant.args" \
        "$SCRIPT_DIR/build-xcframework-sentry.sh" --variant "$variant" --sdks iphoneos --slices-only \
        --output-dir "$WORK_DIR/producer" > "$WORK_DIR/$variant.log" 2>&1 || status=$?
    if [[ "$status" != 42 ]] || ! grep -Fxq 'SWIFT_OPTIMIZATION_LEVEL=-Osize' "$WORK_DIR/$variant.args"; then
        log_error "$variant did not archive with the SDK's release size optimization; see $WORK_DIR/$variant.log"
        exit 1
    fi
done

log_info 'All archive architecture, optimization and debug-map regressions passed.'
