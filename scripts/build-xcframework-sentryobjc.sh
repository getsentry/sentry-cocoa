#!/bin/bash
#
# Builds a SentryObjC-Static.xcframework locally.
#
# Orchestrates the per-SDK slice builds (sequentially) and then assembles
# the final xcframework. For CI, each slice runs as a separate parallel job;
# this script is the local equivalent that runs them in sequence.
#
# Both development configurations embed KSCrash. With --v10 the package uses
# SDK_V10=1 for the remaining V10 development settings. The packaged headers
# are copies with every SDK_V10 gate resolved, so consumers see the V10 API
# without defining SDK_V10 themselves. The Release workflow builds the same V10
# slices in parallel jobs.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./ci-utils.sh disable=SC1091
source "$SCRIPT_DIR/ci-utils.sh"
# shellcheck source=./tools.sh disable=SC1091
source "$SCRIPT_DIR/tools.sh"
# shellcheck source=./xcframework-utils.sh disable=SC1091
source "$SCRIPT_DIR/xcframework-utils.sh"

OUTPUT_DIR="XCFrameworkBuildPath"
SDKS="iphoneos,iphonesimulator,macosx,maccatalyst,appletvos,appletvsimulator,watchos,watchsimulator,xros,xrsimulator"
PACKAGE_PATH=""
CONFIGURATION="Release"
VARIANT="static"
V10="false"

usage() {
    log_info "Usage: $0"
    log_info "  --output-dir <path>       Output directory (default: XCFrameworkBuildPath)"
    log_info "  --configuration <name>    Xcode configuration (default: Release)"
    log_info "  --sdks <list>             Comma-separated SDKs (default: all Apple SDKs)"
    log_info "  --package-path <path>     Swift Package root (default: repo root)"
    log_info "  --variant <type>          static, dynamic, or both (default: static)"
    log_info "  --v10                     Build with V10 development settings for local debugging"
    exit 1
}

while [[ $# -gt 0 ]]; do
    case $1 in
        --output-dir)      OUTPUT_DIR="$2";     shift 2 ;;
        --configuration)   CONFIGURATION="$2";  shift 2 ;;
        --sdks)            SDKS="$2";           shift 2 ;;
        --package-path)    PACKAGE_PATH="$2";   shift 2 ;;
        --variant)         VARIANT="$2";        shift 2 ;;
        --v10)             V10="true";          shift ;;
        -h|--help)         usage ;;
        *)                 log_error "Unknown argument: $1"; usage ;;
    esac
done

if [ -z "$PACKAGE_PATH" ]; then
    PACKAGE_PATH="$(cd "$SCRIPT_DIR/.." && pwd)"
fi

HEADERS_DIR="$PACKAGE_PATH/Sources/SentryObjC/Public"

if [ ! -d "$HEADERS_DIR" ]; then
    log_error "Public headers directory not found at $HEADERS_DIR"
    exit 1
fi

case "$VARIANT" in
    static|dynamic|both) ;;
    *) log_error "Unknown variant: $VARIANT (expected static, dynamic, or both)"; exit 1 ;;
esac

if [ -z "$SDKS" ] || [ "$SDKS" = "AllSDKs" ]; then
    SDKS="iphoneos,iphonesimulator,macosx,maccatalyst,appletvos,appletvsimulator,watchos,watchsimulator,xros,xrsimulator"
fi

if [ "$V10" = "true" ]; then
    # Package.swift reads SDK_V10 from the environment of every xcodebuild invocation below.
    export SDK_V10=1

    # Resolve the SDK_V10 gates so the packaged headers match the binary.
    V10_HEADERS_DIR="$OUTPUT_DIR/headers/SentryObjC-V10"
    "$SCRIPT_DIR/resolve-sentryobjc-v10-headers.sh" --headers "$HEADERS_DIR" --output-dir "$V10_HEADERS_DIR"
    HEADERS_DIR="$V10_HEADERS_DIR"
    log_info "Building V10 with resolved headers at $HEADERS_DIR"
fi

rm -rf "$OUTPUT_DIR/archive/SentryObjC" "$OUTPUT_DIR/DerivedData" "$OUTPUT_DIR/lib/SentryObjC" "$OUTPUT_DIR/framework/SentryObjC"

PACKAGE_FILES=()
for f in "$PACKAGE_PATH"/Package.swift "$PACKAGE_PATH"/Package@swift-*.swift; do
    [ -f "$f" ] && PACKAGE_FILES+=("$f")
done

for f in "${PACKAGE_FILES[@]}"; do
    cp "$f" "$f.bak"
done
trap 'for f in "${PACKAGE_FILES[@]}"; do mv "$f.bak" "$f"; done' EXIT

"$SCRIPT_DIR/prepare-package.sh" --strip-binary-targets true

# The trait-aware manifests only declare the SentryObjC product, and its scheme, for packaging.
export SENTRY_BUILD_OBJC_XCFRAMEWORK=1

IFS=',' read -r -a sdk_list <<< "$SDKS"

for sdk in "${sdk_list[@]}"; do
    "$SCRIPT_DIR/build-static-library.sh" \
        --scheme SentryObjC \
        --architecture-target SentryObjCCompat \
        --sdk "$sdk" \
        --output-dir "$OUTPUT_DIR" \
        --package-path "$PACKAGE_PATH" \
        --configuration "$CONFIGURATION"
done

if [ "$VARIANT" = "static" ] || [ "$VARIANT" = "both" ]; then
    "$SCRIPT_DIR/assemble-xcframework-sentryobjc.sh" \
        --sdks "$SDKS" \
        --lib-path-template "$OUTPUT_DIR/lib/SentryObjC/SDK_NAME/libSentryObjC.a" \
        --headers "$HEADERS_DIR" \
        --output-name "SentryObjC-Static"
    log_info "Done: SentryObjC-Static.xcframework"
fi

if [ "$VARIANT" = "dynamic" ] || [ "$VARIANT" = "both" ]; then
    version="$(read_xcconfig_value_or_exit --key MARKETING_VERSION --file "$PACKAGE_PATH/Sources/Configuration/Versioning.xcconfig")"
    for sdk in "${sdk_list[@]}"; do
        archs="$(sdk_base_architectures "$sdk")"
        "$SCRIPT_DIR/package-framework-slice.sh" \
            --product-type dynamic \
            --framework-name SentryObjC \
            --version "$version" \
            --sdk "$sdk" \
            --archs "$archs" \
            --static-lib "$OUTPUT_DIR/lib/SentryObjC/$sdk/libSentryObjC-Debug.a" \
            --headers "$HEADERS_DIR" \
            --output-dir "$OUTPUT_DIR"
    done

    "$SCRIPT_DIR/assemble-xcframework-sentryobjc.sh" \
        --sdks "$SDKS" \
        --framework-path-template "$OUTPUT_DIR/framework/SentryObjC/SDK_NAME/SentryObjC.framework" \
        --output-name "SentryObjC-Dynamic"
    log_info "Done: SentryObjC-Dynamic.xcframework"
fi
