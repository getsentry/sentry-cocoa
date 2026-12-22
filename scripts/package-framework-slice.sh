#!/bin/bash
#
# Packages a prebuilt static library as one .framework slice with headers,
# optional modules, and resources. Select static or dynamic linkage with --product-type.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./ci-utils.sh disable=SC1091
source "$SCRIPT_DIR/ci-utils.sh"
# shellcheck source=./tools.sh disable=SC1091
source "$SCRIPT_DIR/tools.sh"

SDK=""
STATIC_LIB=""
HEADERS_DIR=""
OUTPUT_DIR=""
FRAMEWORK_NAME=""
MODULES_DIR=""
RESOURCES_DIR=""
VERSION=""
PRESERVE_VERSION=false
PRESERVE_OBJECTS=false
ARCHS=""
MERGEABLE=false
PRODUCT_TYPE=""

usage() {
    log_info "Usage: $0"
    log_info "  -d, --sdk <name>              Target SDK (required)"
    log_info "  -l, --static-lib <path>       Path to the static library (required)"
    log_info "  -H, --headers <path>          Path to public headers directory (required)"
    log_info "  -o, --output-dir <path>       Output directory (required)"
    log_info "  -v, --version <semver>        Framework version string (required)"
    log_info "  -V, --preserve-version        Use --version verbatim for both bundle version keys (always enabled for static slices)"
    log_info "  -n, --framework-name <name>   Framework/module name (required)"
    log_info "  -t, --product-type <type>     Framework linkage: static or dynamic (required)"
    log_info "  -A, --archs <list>            Space-separated architectures to link (required)"
    log_info "  -P, --preserve-objects        Keep individual archive members (static only; requires category anchors)"
    log_info "  -M, --mergeable <true|false>  Link with -make_mergeable (default: false)"
    log_info "  -m, --modules <path>          Prepared modules directory, including an optional modulemap (optional)"
    log_info "  -r, --resources <path>        Prepared resources directory (optional)"
    exit 1
}

while [[ $# -gt 0 ]]; do
    if [[ "$1" == -P || "$1" == --preserve-objects ]]; then
        PRESERVE_OBJECTS=true
        shift
        continue
    fi
    if [[ "$1" == -V || "$1" == --preserve-version ]]; then
        PRESERVE_VERSION=true
        shift
        continue
    fi
    if [[ "$1" != -h && "$1" != --help ]] && [[ $# -lt 2 || "$2" == --* ]]; then
        log_error "Missing value for $1"
        usage
    fi
    case $1 in
        -d|--sdk)         SDK="$2";         shift 2 ;;
        -l|--static-lib)  STATIC_LIB="$2";  shift 2 ;;
        -H|--headers)     HEADERS_DIR="$2";  shift 2 ;;
        -o|--output-dir)  OUTPUT_DIR="$2";   shift 2 ;;
        -v|--version)     VERSION="$2";      shift 2 ;;
        -n|--framework-name) FRAMEWORK_NAME="$2"; shift 2 ;;
        -t|--product-type) PRODUCT_TYPE="$2"; shift 2 ;;
        -A|--archs) ARCHS="$2"; shift 2 ;;
        -M|--mergeable) MERGEABLE="$2"; shift 2 ;;
        -m|--modules) MODULES_DIR="$2"; shift 2 ;;
        -r|--resources) RESOURCES_DIR="$2"; shift 2 ;;
        -h|--help)     usage ;;
        *)             log_error "Unknown argument: $1"; usage ;;
    esac
done

if [[ "$MERGEABLE" != true && "$MERGEABLE" != false ]]; then
    log_error "--mergeable must be true or false"
    usage
fi
if [[ -z "$PRODUCT_TYPE" ]]; then
    log_error "--product-type is required"
    usage
fi
if [[ "$PRODUCT_TYPE" != static && "$PRODUCT_TYPE" != dynamic ]]; then
    log_error "--product-type must be static or dynamic"
    usage
fi
if [[ "$PRODUCT_TYPE" != static && "$PRESERVE_OBJECTS" == true ]]; then
    log_error "--preserve-objects requires a static framework"
    usage
fi
if [[ "$PRODUCT_TYPE" == static && "$MERGEABLE" == true ]]; then
    log_error "--mergeable requires a dynamic framework"
    usage
fi
if [ -z "$SDK" ]; then
    log_error "Error: --sdk is required"
    usage
fi
read -r -a archs <<< "$ARCHS"
if [[ ${#archs[@]} -eq 0 ]]; then
    log_error "Error: --archs is required"
    usage
fi
if [ -z "$STATIC_LIB" ]; then
    log_error "Error: --static-lib is required"
    usage
fi
if [ ! -f "$STATIC_LIB" ]; then
    log_error "Static library not found: $STATIC_LIB"
    exit 1
fi
if [ -z "$HEADERS_DIR" ]; then
    log_error "Error: --headers is required"
    usage
fi
if [ ! -d "$HEADERS_DIR" ]; then
    log_error "Headers directory not found: $HEADERS_DIR"
    exit 1
fi

if [ -z "$OUTPUT_DIR" ]; then
    log_error "--output-dir is required"
    usage
fi
if [ -z "$FRAMEWORK_NAME" ]; then
    log_error "--framework-name is required"
    usage
fi
if [ -z "$VERSION" ]; then
    log_error "--version is required"
    usage
fi

if [[ ! "$FRAMEWORK_NAME" =~ ^[A-Za-z_][A-Za-z_0-9]*$ ]]; then
    log_error "Invalid framework module name: $FRAMEWORK_NAME"
    exit 1
fi
if [ -n "$MODULES_DIR" ] && [ ! -d "$MODULES_DIR" ]; then
    log_error "Modules directory not found: $MODULES_DIR"
    exit 1
fi
if [ -n "$RESOURCES_DIR" ] && [ ! -d "$RESOURCES_DIR" ]; then
    log_error "Resources directory not found: $RESOURCES_DIR"
    exit 1
fi

if [[ "$PRODUCT_TYPE" == static || "$PRESERVE_VERSION" == true ]]; then
    # The SDK producer stamps non-release CI builds with +SHA to distinguish commits.
    BUNDLE_SHORT_VERSION="$VERSION"
    BUNDLE_VERSION="$VERSION"
else
    BUNDLE_SHORT_VERSION="${VERSION%%+*}"
    BUNDLE_VERSION="${BUNDLE_SHORT_VERSION%%-*}"
fi

deployment_targets_xcconfig="$SCRIPT_DIR/../Sources/Configuration/DeploymentTargets.xcconfig"
if [ ! -f "$deployment_targets_xcconfig" ]; then
    log_error "DeploymentTargets.xcconfig not found at $deployment_targets_xcconfig"
    exit 1
fi

DT_IOS="$(read_xcconfig_value_or_exit --key IPHONEOS_DEPLOYMENT_TARGET --file "$deployment_targets_xcconfig")"
DT_MACOS="$(read_xcconfig_value_or_exit --key MACOSX_DEPLOYMENT_TARGET --file "$deployment_targets_xcconfig")"
DT_TVOS="$(read_xcconfig_value_or_exit --key TVOS_DEPLOYMENT_TARGET --file "$deployment_targets_xcconfig")"
DT_WATCHOS="$(read_xcconfig_value_or_exit --key WATCHOS_DEPLOYMENT_TARGET --file "$deployment_targets_xcconfig")"
DT_XROS="$(read_xcconfig_value_or_exit --key XROS_DEPLOYMENT_TARGET --file "$deployment_targets_xcconfig")"

SYSTEM_LIBS=( z c++ )
# Preserve the shipped framework's load commands. Autolinking adds every other framework as a
# strong dependency. Do not list UI frameworks here: that links them into no-UI variants.
# Foundation comes first so NSURL* symbols bind to it instead of adding a CFNetwork load.
REQUIRED_FRAMEWORKS=( Foundation CoreData )
# Link SystemConfiguration only on iOS, Mac Catalyst, macOS and tvOS.
case "$SDK" in
    watchos|watchsimulator|xros|xrsimulator) ;;
    *) REQUIRED_FRAMEWORKS+=( SystemConfiguration ) ;;
esac

target_suffix_for_sdk() {
    case "$1" in
        iphoneos)          echo "apple-ios${DT_IOS}" ;;
        iphonesimulator)   echo "apple-ios${DT_IOS}-simulator" ;;
        macosx)            echo "apple-macos${DT_MACOS}" ;;
        maccatalyst)       echo "apple-ios${DT_IOS}-macabi" ;;
        appletvos)         echo "apple-tvos${DT_TVOS}" ;;
        appletvsimulator)  echo "apple-tvos${DT_TVOS}-simulator" ;;
        watchos)           echo "apple-watchos${DT_WATCHOS}" ;;
        watchsimulator)    echo "apple-watchos${DT_WATCHOS}-simulator" ;;
        xros)              echo "apple-xros${DT_XROS}" ;;
        xrsimulator)       echo "apple-xros${DT_XROS}-simulator" ;;
        *)                 log_error "Unknown SDK: $1"; exit 1 ;;
    esac
}

is_macos_layout() {
    [ "$1" = "macosx" ] || [ "$1" = "maccatalyst" ]
}

minimum_os_version_for_sdk() {
    case "$1" in
        iphoneos|iphonesimulator)              echo "$DT_IOS" ;;
        macosx|maccatalyst)                    echo "$DT_MACOS" ;;
        appletvos|appletvsimulator)            echo "$DT_TVOS" ;;
        watchos|watchsimulator)                echo "$DT_WATCHOS" ;;
        xros|xrsimulator)                      echo "$DT_XROS" ;;
        *)                                     log_error "Unknown SDK: $1"; exit 1 ;;
    esac
}

os_version_key_for_sdk() {
    if is_macos_layout "$1"; then
        echo "LSMinimumSystemVersion"
    else
        echo "MinimumOSVersion"
    fi
}

supported_platforms_for_sdk() {
    case "$1" in
        iphoneos)          echo "iPhoneOS" ;;
        iphonesimulator)   echo "iPhoneSimulator" ;;
        macosx)            echo "MacOSX" ;;
        maccatalyst)       echo "MacOSX" ;;
        appletvos)         echo "AppleTVOS" ;;
        appletvsimulator)  echo "AppleTVSimulator" ;;
        watchos)           echo "WatchOS" ;;
        watchsimulator)    echo "WatchSimulator" ;;
        xros)              echo "XROS" ;;
        xrsimulator)       echo "XRSimulator" ;;
        *)                 log_error "Unknown SDK: $1"; exit 1 ;;
    esac
}

# Device families the framework supports on each platform; macOS has none.
device_family_for_sdk() {
    case "$1" in
        iphoneos|iphonesimulator)    echo "1 2" ;;
        maccatalyst)                 echo "2" ;;
        appletvos|appletvsimulator)  echo "3" ;;
        watchos|watchsimulator)      echo "4" ;;
        xros|xrsimulator)            echo "7" ;;
        macosx)                      ;;
        *)                           log_error "Unknown SDK: $1"; exit 1 ;;
    esac
}

# Print the Info.plist entries describing the platform's devices.
device_plist_entries_for_sdk() {
    local family families
    read -r -a families <<< "$(device_family_for_sdk "$1")"
    if [ "${#families[@]}" -gt 0 ]; then
        echo "  <key>UIDeviceFamily</key>"
        echo "  <array>"
        for family in "${families[@]}"; do
            echo "    <integer>$family</integer>"
        done
        echo "  </array>"
    fi
    # Only iOS device slices declare a capability, also when they include arm64e.
    if [ "$1" = "iphoneos" ]; then
        echo "  <key>UIRequiredDeviceCapabilities</key>"
        echo "  <array>"
        echo "    <string>arm64</string>"
        echo "  </array>"
    fi
}

# Without a relocatable link, check each member's LC_BUILD_VERSION ourselves.
# The same CPU architecture can target several platforms (mach-o/loader.h).
validate_archive_platform() {
    local arch="$1" platform
    case "$SDK" in
        macosx)           platform=1 ;;
        iphoneos)         platform=2 ;;
        appletvos)        platform=3 ;;
        watchos)          platform=4 ;;
        maccatalyst)      platform=6 ;;
        iphonesimulator)  platform=7 ;;
        appletvsimulator) platform=8 ;;
        watchsimulator)   platform=9 ;;
        xros)             platform=11 ;;
        xrsimulator)      platform=12 ;;
        *) log_error "Unknown SDK: $SDK"; exit 1 ;;
    esac
    if ! xcrun otool -arch "$arch" -l "$STATIC_LIB" | LC_ALL=C awk -v expected="$platform" '
        /^Archive : / { archive = 1 }
        /^Load command 0$/ { objects++ }
        $1 == "cmd" { build = ($2 == "LC_BUILD_VERSION") }
        build && $1 == "platform" { if ($2 != expected) bad = 1; versions++ }
        END { exit !archive || !objects || versions != objects || bad }'; then
        log_error "Expected a $SDK archive (Mach-O platform $platform) for $arch: $STATIC_LIB"
        exit 1
    fi
}

FW_DIR="$OUTPUT_DIR/framework/$FRAMEWORK_NAME/$SDK/$FRAMEWORK_NAME.framework"
rm -rf "$FW_DIR"

# ld can ignore an incompatible archive and still link the empty Swift file successfully.
for arch in "${archs[@]}"; do
    if ! xcrun lipo "$STATIC_LIB" -verify_arch "$arch"; then
        log_error "$STATIC_LIB is missing required architecture: $arch"
        exit 1
    fi
    if [[ "$PRESERVE_OBJECTS" == true ]]; then validate_archive_platform "$arch"; fi
done

begin_group "Build $FRAMEWORK_NAME.framework for $SDK"

# --- Create framework structure ---
if is_macos_layout "$SDK"; then
    versioned="$FW_DIR/Versions/A"
    mkdir -p "$versioned/Headers" "$versioned/Modules" "$versioned/Resources"
    # Homebrew coreutils can put GNU ln ahead of /bin/ln; it rejects -h, breaking framework packaging.
    # -n preserves the same no-dereference behavior on both GNU and BSD ln.
    ln -sfn A "$FW_DIR/Versions/Current"
    ln -sfn Versions/Current/Headers "$FW_DIR/Headers"
    ln -sfn Versions/Current/Modules "$FW_DIR/Modules"
    ln -sfn Versions/Current/Resources "$FW_DIR/Resources"
    ln -sfn "Versions/Current/$FRAMEWORK_NAME" "$FW_DIR/$FRAMEWORK_NAME"
    modules_dir="$versioned/Modules"
    binary_path="$versioned/$FRAMEWORK_NAME"
    resources_dir="$versioned/Resources"
else
    mkdir -p "$FW_DIR/Headers" "$FW_DIR/Modules"
    modules_dir="$FW_DIR/Modules"
    binary_path="$FW_DIR/$FRAMEWORK_NAME"
    resources_dir="$FW_DIR"
fi

# Prepared inputs are copied verbatim; product-specific transformations belong to the caller.
cp -R "$HEADERS_DIR"/. "$FW_DIR/Headers/"
if [ -n "$MODULES_DIR" ]; then
    cp -R "$MODULES_DIR"/. "$modules_dir/"
fi
if [ -n "$RESOURCES_DIR" ]; then
    cp -R "$RESOURCES_DIR"/. "$resources_dir/"
fi

# Preserve a supplied module map, or generate the existing headers-only framework module.
if [ ! -f "$modules_dir/module.modulemap" ]; then
    cat > "$modules_dir/module.modulemap" <<EOF
framework module $FRAMEWORK_NAME {
  umbrella header "$FRAMEWORK_NAME.h"
  export *
  module * { export * }
}
EOF
fi

MIN_OS_VERSION="$(minimum_os_version_for_sdk "$SDK")"
SUPPORTED_PLATFORM="$(supported_platforms_for_sdk "$SDK")"
OS_VERSION_KEY="$(os_version_key_for_sdk "$SDK")"
DEVICE_PLIST_ENTRIES="$(device_plist_entries_for_sdk "$SDK")"

# Catalyst links against the macOS SDK, so Xcode records macOS platform and SDK metadata.
link_sdk="$SDK"
if [ "$SDK" = maccatalyst ]; then link_sdk=macosx; fi
sysroot="$(xcrun --sdk "$link_sdk" --show-sdk-path)"
platform_dir="$(xcrun --sdk "$link_sdk" --show-sdk-platform-path)"
sdk_name="$(plutil -extract CanonicalName raw "$sysroot/SDKSettings.plist")"
sdk_build="$(xcrun --sdk "$link_sdk" --show-sdk-build-version)"
platform_version="$(xcrun --sdk "$link_sdk" --show-sdk-platform-version)"
platform_build="$(plutil -extract ProductBuildVersion raw "$platform_dir/version.plist")"
compiler_id="$(plutil -extract DefaultProperties.DEFAULT_COMPILER raw "$platform_dir/Info.plist")"

# Use the selected Xcode's version, not the version of Xcode that built Xcode.app itself.
developer_dir="$(xcode-select -p)"
xcode_plist="$developer_dir/../version.plist"
xcode_build="$(plutil -extract ProductBuildVersion raw "$xcode_plist")"
xcode_version="$(plutil -extract CFBundleShortVersionString raw "$xcode_plist" | awk -F. '{printf "%02d%d%d", $1, $2, $3}')"

cat > "$resources_dir/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
 "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>$FRAMEWORK_NAME</string>
  <key>CFBundleIdentifier</key>
  <string>io.sentry.$FRAMEWORK_NAME</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>$FRAMEWORK_NAME</string>
  <key>CFBundlePackageType</key>
  <string>FMWK</string>
  <key>CFBundleShortVersionString</key>
  <string>$BUNDLE_SHORT_VERSION</string>
  <key>CFBundleSupportedPlatforms</key>
  <array>
    <string>$SUPPORTED_PLATFORM</string>
  </array>
  <key>CFBundleVersion</key>
  <string>$BUNDLE_VERSION</string>
  <key>DTCompiler</key>
  <string>$compiler_id</string>
  <key>DTPlatformBuild</key>
  <string>$platform_build</string>
  <key>DTPlatformName</key>
  <string>$link_sdk</string>
  <key>DTPlatformVersion</key>
  <string>$platform_version</string>
  <key>DTSDKBuild</key>
  <string>$sdk_build</string>
  <key>DTSDKName</key>
  <string>$sdk_name</string>
  <key>DTXcode</key>
  <string>$xcode_version</string>
  <key>DTXcodeBuild</key>
  <string>$xcode_build</string>
  <key>$OS_VERSION_KEY</key>
  <string>$MIN_OS_VERSION</string>${DEVICE_PLIST_ENTRIES:+
$DEVICE_PLIST_ENTRIES}
</dict>
</plist>
EOF

target_suffix="$(target_suffix_for_sdk "$SDK")"
link_dir="$(mktemp -d "${TMPDIR:-/tmp}/$FRAMEWORK_NAME.XXXXXX")"
trap 'rm -rf "$link_dir"' EXIT

if [[ "$PRODUCT_TYPE" == static ]]; then
    if [[ "$PRESERVE_OBJECTS" == true ]]; then
        input_archs="$(xcrun lipo -archs "$STATIC_LIB")"
        if [[ "$input_archs" == "${archs[*]}" ]]; then
            cp "$STATIC_LIB" "$binary_path"
        else
            extract=()
            for arch in "${archs[@]}"; do extract+=(-extract "$arch"); done
            xcrun lipo "$STATIC_LIB" "${extract[@]}" -output "$binary_path"
        fi
    else
        # Fold category-only objects into the same archive member as the SDK symbols.
        # This retains Objective-C categories without consumer-side linker flags.
        libraries=()
        for arch in "${archs[@]}"; do
            xcrun clang -target "$arch-$target_suffix" -isysroot "$sysroot" -nostdlib \
                -Wl,-r,-keep_private_externs -Xlinker -force_load -Xlinker "$STATIC_LIB" -o "$link_dir/$arch.o"
            xcrun libtool -static -o "$link_dir/$arch.a" "$link_dir/$arch.o"
            libraries+=("$link_dir/$arch.a")
        done
        xcrun lipo -create "${libraries[@]}" -output "$binary_path"
    fi
    # Match the Xcode static bundle's App Store workaround; object deployment targets stay unchanged.
    plutil -replace MinimumOSVersion -string 100.0 "$resources_dir/Info.plist"
    log_info "Static framework slice built: $FW_DIR"
    end_group
    exit 0
fi

# --- Resolve framework dependencies ---
catalyst_fw_path=""
if [ "$SDK" = "maccatalyst" ]; then
    catalyst_fw_path="$sysroot/System/iOSSupport/System/Library/Frameworks"
fi

log_info "  SDK:             $SDK"
log_info "  Static lib:      $STATIC_LIB"
log_info "  Frameworks:      ${REQUIRED_FRAMEWORKS[*]}"

# --- Build linker flags ---
linker_flags=()
linker_flags+=( -Xlinker -install_name -Xlinker "@rpath/$FRAMEWORK_NAME.framework/$FRAMEWORK_NAME" )
linker_flags+=( -Xlinker -rpath -Xlinker "@executable_path/Frameworks" )
# Lets a framework that embeds this one find it next to itself.
linker_flags+=( -Xlinker -rpath -Xlinker "@loader_path/Frameworks" )
# Xcode dead-strips every slice except macOS and Mac Catalyst.
if ! is_macos_layout "$SDK"; then
    linker_flags+=( -Xlinker -dead_strip )
fi
linker_flags+=( -Xlinker -force_load -Xlinker "$STATIC_LIB" )
linker_flags+=( -Xlinker -compatibility_version -Xlinker 1 )
linker_flags+=( -Xlinker -current_version -Xlinker 1 )
if [ "$SDK" = "maccatalyst" ]; then
    linker_flags+=( -Xlinker -F -Xlinker "$catalyst_fw_path" )
fi
if [[ "$MERGEABLE" == true ]]; then
    linker_flags+=( -Xlinker -make_mergeable )
fi
for fw in "${REQUIRED_FRAMEWORKS[@]}"; do
    linker_flags+=( -framework "$fw" )
done
for lib in "${SYSTEM_LIBS[@]}"; do
    linker_flags+=( -l"$lib" )
done

# --- Link per architecture ---
dummy_swift="$link_dir/empty.swift"
echo "" > "$dummy_swift"

arch_binaries=()
for arch in "${archs[@]}"; do
    target="$arch-$target_suffix"
    log_info "  Linking arch: $arch ($target)"

    arch_output="$link_dir/$arch"
    # Without SDKROOT the clang linker driver assumes the macOS SDK and warns for other platforms.
    SDKROOT="$sysroot" xcrun swiftc \
        "$dummy_swift" \
        -emit-library \
        -target "$target" \
        -sdk "$sysroot" \
        "${linker_flags[@]}" \
        -o "$arch_output"
    arch_binaries+=( "$arch_output" )
done

# --- Create universal binary ---
if [ "${#arch_binaries[@]}" -gt 1 ]; then
    xcrun lipo -create "${arch_binaries[@]}" -output "$binary_path"
else
    cp "${arch_binaries[0]}" "$binary_path"
fi

dsym_path="$OUTPUT_DIR/framework/$FRAMEWORK_NAME/$SDK/$FRAMEWORK_NAME.framework.dSYM"
log_info "  Generating dSYM: $dsym_path"
xcrun dsymutil "$binary_path" -o "$dsym_path"

log_info "  Stripping debug symbols from binary"
xcrun strip -x "$binary_path"

end_group

log_info "Dynamic slice $SDK built: $FW_DIR"
log_info "  Binary size: $(du -h "$binary_path" | cut -f1)"
