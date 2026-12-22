#!/bin/bash
#
# Builds a single static library slice via SPM.
#
# Archives the selected SPM scheme for a given SDK and merges its target
# objects into two libraries: a stripped static distribution and an unstripped
# intermediate used to generate the dynamic framework dSYM.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./ci-utils.sh disable=SC1091
source "$SCRIPT_DIR/ci-utils.sh"
# shellcheck source=./tools.sh disable=SC1091
source "$SCRIPT_DIR/tools.sh"
# shellcheck source=./xcframework-utils.sh disable=SC1091
source "$SCRIPT_DIR/xcframework-utils.sh"

SDK=""
OUTPUT_DIR=""
PACKAGE_PATH=""
CONFIGURATION=""
SCHEME=""
ARCHITECTURE_TARGET=""
ARCHS=""
SWIFT_OPTIMIZATION_LEVEL=""
PRESERVE_OBJECTS=false

usage() {
    log_info "Usage: $0"
    log_info "  -d, --sdk <name>                  Target SDK (required)"
    log_info "  -o, --output-dir <path>           Output directory (required)"
    log_info "  -p, --package-path <path>         Swift Package root (required)"
    log_info "  -c, --configuration <name>        Xcode configuration (required)"
    log_info "  -s, --scheme <name>               Package scheme and output library name (required)"
    log_info "  -A, --archs <list>                Xcode archive architectures (default: package settings)"
    log_info "  -O, --swift-optimization-level <flag>  Override the package Swift optimization level (optional)"
    log_info "  -P, --preserve-objects            Archive individual objects instead of prelinking each target"
    log_info "  -a, --architecture-target <name>  Archived target whose architectures are required (required)"
    exit 1
}

while [[ $# -gt 0 ]]; do
    if [[ "$1" == -P || "$1" == --preserve-objects ]]; then
        PRESERVE_OBJECTS=true
        shift
        continue
    fi
    if [[ "$1" != -h && "$1" != --help ]] && [[ $# -lt 2 || "$2" == --* ]]; then
        log_error "Missing value for $1"
        usage
    fi
    case $1 in
        -d|--sdk)            SDK="$2";            shift 2 ;;
        -o|--output-dir)     OUTPUT_DIR="$2";     shift 2 ;;
        -p|--package-path)   PACKAGE_PATH="$2";   shift 2 ;;
        -c|--configuration)  CONFIGURATION="$2";  shift 2 ;;
        -s|--scheme)         SCHEME="$2";         shift 2 ;;
        -A|--archs) ARCHS="$2"; shift 2 ;;
        -O|--swift-optimization-level) SWIFT_OPTIMIZATION_LEVEL="$2"; shift 2 ;;
        -a|--architecture-target) ARCHITECTURE_TARGET="$2"; shift 2 ;;
        -h|--help)        usage ;;
        *)                log_error "Unknown argument: $1"; usage ;;
    esac
done

if [ -z "$SDK" ]; then
    log_error "Error: --sdk is required"
    usage
fi

if [ -z "$OUTPUT_DIR" ]; then
    log_error "--output-dir is required"
    usage
fi
if [ -z "$PACKAGE_PATH" ]; then
    log_error "--package-path is required"
    usage
fi
if [ -z "$CONFIGURATION" ]; then
    log_error "--configuration is required"
    usage
fi
if [ -z "$SCHEME" ]; then
    log_error "--scheme is required"
    usage
fi
if [ -z "$ARCHITECTURE_TARGET" ]; then
    log_error "--architecture-target is required"
    usage
fi

if [ ! -f "$PACKAGE_PATH/Package.swift" ]; then
    log_error "Package.swift not found at $PACKAGE_PATH"
    exit 1
fi

ARCHIVE_DIR="$OUTPUT_DIR/archive/$SCHEME"
DERIVED_DATA="$OUTPUT_DIR/DerivedData"
LIB_DIR="$OUTPUT_DIR/lib/$SCHEME"
SDK_VERSION="$(read_xcconfig_value_or_exit --key MARKETING_VERSION \
    --file "$PACKAGE_PATH/Sources/Configuration/Versioning.xcconfig")"
SWIFT_USER_MODULE_VERSION="$(read_swift_user_module_version \
    --file "$PACKAGE_PATH/Sources/Configuration/Versioning.xcconfig")"

destination="$(destination_for_sdk "$SDK")"
archive_path="$ARCHIVE_DIR/$SDK.xcarchive"

archive_dir="$LIB_DIR/$SDK"
static_lib="$archive_dir/lib${SCHEME}.a"
debug_static_lib="$archive_dir/lib${SCHEME}-Debug.a"
# A failed archive, inspection or strip must not leave an earlier distributable looking current.
rm -f "$static_lib"
mkdir -p "$ARCHIVE_DIR" "$LIB_DIR"

# Resolve into the archive's package cache before selecting its generated scheme.
# Xcode 26 can lose that scheme when the first checkout regenerates schemes mid-archive.
begin_group "Resolve package schemes"
xcodebuild -list -workspace "$PACKAGE_PATH" \
    -clonedSourcePackagesDirPath "$DERIVED_DATA/SourcePackages" \
    2>&1 | tee "$ARCHIVE_DIR/$SDK-resolve.log"
end_group

# Archive clears its intermediates first, so keep the verifier's module-map link outside them.
module_maps="$OUTPUT_DIR/modulemaps/$SCHEME/$SDK"
mkdir -p "$module_maps" "$DERIVED_DATA"
module_maps="$(cd "$module_maps" && pwd)"
platform_suffix="-$SDK"
if [ "$SDK" = macosx ]; then platform_suffix=""; fi
generated_maps="$(cd "$DERIVED_DATA" && pwd)/Build/Intermediates.noindex/ArchiveIntermediates/$SCHEME/IntermediateBuildFilesPath/GeneratedModuleMaps$platform_suffix"
ln -sf "$generated_maps/SentryHeaders.modulemap" "$module_maps/module.modulemap"

begin_group "Archive $SCHEME for $SDK"
log_info "  SDK:            $SDK"
log_info "  Destination:    $destination"
log_info "  Archive path:   $archive_path"

archive_settings=()
if [[ "$PRESERVE_OBJECTS" == true ]]; then
    # Apple strip can skip symbol-less x86_64 members and leave producer paths
    # in their DWARF. Only the dynamic producer needs debug info for a dSYM.
    archive_settings+=(MACH_O_TYPE=staticlib GCC_GENERATE_DEBUGGING_SYMBOLS=NO
        "GCC_PREPROCESSOR_DEFINITIONS=\$(inherited) SENTRY_STATIC_XCFRAMEWORK=1")
fi
# Do not ship Objective-C assertions in release binaries.
if [[ "$CONFIGURATION" == Release ]]; then archive_settings+=(ENABLE_NS_ASSERTIONS=NO); fi
if [[ -n "$ARCHS" ]]; then archive_settings+=("ARCHS=$ARCHS" ONLY_ACTIVE_ARCH=NO); fi
if [[ -n "$SWIFT_OPTIMIZATION_LEVEL" ]]; then archive_settings+=("SWIFT_OPTIMIZATION_LEVEL=$SWIFT_OPTIMIZATION_LEVEL"); fi
set -o pipefail && NSUnbufferedIO=YES xcodebuild archive \
    -workspace "$PACKAGE_PATH" \
    -scheme "$SCHEME" \
    -configuration "$CONFIGURATION" \
    -destination "$destination" \
    -archivePath "$archive_path" \
    -derivedDataPath "$DERIVED_DATA" \
    -clonedSourcePackagesDirPath "$DERIVED_DATA/SourcePackages" \
    "${archive_settings[@]+"${archive_settings[@]}"}" \
    SKIP_INSTALL=NO \
    BUILD_LIBRARY_FOR_DISTRIBUTION=YES \
    VERSIONING_SYSTEM=apple-generic \
    CURRENT_PROJECT_VERSION="$SDK_VERSION" \
    SWIFT_USER_MODULE_VERSION="$SWIFT_USER_MODULE_VERSION" \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGN_IDENTITY= \
    ENABLE_CODE_COVERAGE=NO \
    "SWIFT_INCLUDE_PATHS=\$(inherited) \"$module_maps\" \"$PACKAGE_PATH/Sources/Sentry/Public\"" \
    2>&1 | tee "$ARCHIVE_DIR/$SDK.log" | xcbeautify --preserve-unbeautified
end_group

# Do not hide a partial find failure behind process substitution.
products_list="$ARCHIVE_DIR/$SDK-products"
find "$archive_path/Products" -type f -name "*.o" -print0 > "$products_list"
objects=()
while IFS= read -r -d '' object; do
    objects+=( "$object" )
done < "$products_list"

if [ ${#objects[@]} -eq 0 ]; then
    log_error "No object files found under $archive_path/Products"
    exit 1
fi

# Dependencies may archive extra legacy architectures that the selected target does not
# support. Distributing their union would advertise incomplete slices (e.g. armv7k).
# Use the target's architecture set, but fail rather than silently omit a required slice.
target_objects=()

for object in "${objects[@]}"; do
    if [ "${object##*/}" = "$ARCHITECTURE_TARGET.o" ]; then
        target_objects+=( "$object" )
    fi
done

if [ "${#target_objects[@]}" -ne 1 ]; then
    log_error "Expected one archived $ARCHITECTURE_TARGET.o, found ${#target_objects[@]}"
    exit 1
fi

target_architectures="$(xcrun lipo -archs "${target_objects[0]}")"
read -r -a target_archs <<< "$target_architectures"
if [ "${#target_archs[@]}" -eq 0 ]; then
    log_error "Could not read archived $ARCHITECTURE_TARGET architectures"
    exit 1
fi

if [[ -n "$ARCHS" ]]; then
    read -r -a requested <<< "$ARCHS"
    if [[ "$(printf '%s\n' "${requested[@]}" | sort)" != "$(printf '%s\n' "${target_archs[@]}" | sort)" ]]; then
        log_error "$SDK: requested [$ARCHS], but $ARCHITECTURE_TARGET contains [${target_archs[*]}]"
        exit 1
    fi
fi

architecture_libraries_dir="$archive_dir/architecture-libraries"
rm -rf "$architecture_libraries_dir"
mkdir -p "$architecture_libraries_dir"

# SwiftPM keeps the .o suffix even when MACH_O_TYPE=staticlib. Reject unexpected
# toolchain output instead of silently shipping prelinked target objects.
validate_archive() {
    local product="$1" arch="$2" input="$1" info members
    info="$(xcrun lipo -info "$product")"
    if [[ "$info" != Non-fat* ]]; then
        input="$architecture_libraries_dir/input.a"
        xcrun lipo "$product" -thin "$arch" -output "$input"
    fi
    if ! members="$(xcrun ar -t "$input")" || ! grep -Eq '\.o$' <<< "$members"; then
        log_error "Expected a static archive of objects for $arch: $product"
        exit 1
    fi
}

for object in "${objects[@]}"; do
    for arch in "${target_archs[@]}"; do
        if ! xcrun lipo "$object" -verify_arch "$arch"; then
            log_error "Missing required $ARCHITECTURE_TARGET architecture ($arch) in $object"
            exit 1
        fi
        if [[ "$PRESERVE_OBJECTS" == true ]]; then validate_archive "$object" "$arch"; fi
    done
done

log_info "  Distribution architectures: ${target_archs[*]}"

create_static_library() {
    local output="$1"
    shift
    local architecture_libraries=()
    for arch in "${target_archs[@]}"; do
        local library
        library="$architecture_libraries_dir/$(basename "$output")-$arch.a"
        xcrun libtool -static -arch_only "$arch" -no_warning_for_no_symbols -o "$library" "$@"
        architecture_libraries+=( "$library" )
    done
    xcrun lipo -create "${architecture_libraries[@]}" -output "$output"
}

begin_group "Create static libraries for $SDK"
log_info "  Objects:      ${#objects[@]} files"
log_info "  Debug output: $debug_static_lib"
# The dynamic framework build uses this unstripped archive to generate its separate dSYM.
# It is an intermediate and is not distributed as the static library.
create_static_library "$debug_static_lib" "${objects[@]}"

log_info "  Static output: $static_lib"
staged_static_lib="$architecture_libraries_dir/lib${SCHEME}.a"
if [[ "$PRESERVE_OBJECTS" == true ]]; then
    # libtool has flattened the target archives without linking their members.
    # Strip the combined archive directly; the arm64_32 ld -r workaround below
    # is only for single relocatable objects, not archives.
    cp "$debug_static_lib" "$staged_static_lib"
    strip -S "$staged_static_lib"
else
    stripped_objects_dir="$archive_dir/stripped-objects"
    rm -rf "$stripped_objects_dir"
    mkdir -p "$stripped_objects_dir"
    stripped_objects=()
    for object in "${objects[@]}"; do
        stripped_object="$stripped_objects_dir/${object##*/}"
        if [ -e "$stripped_object" ]; then
            log_error "Duplicate product object basename: ${object##*/}"
            exit 1
        fi
        cp "$object" "$stripped_object"
        # Remove STABS and DWARF debug-map entries that refer to producer-only CI paths, while
        # retaining all linkable content, including Objective-C categories without global symbols.
        # Keep inspection outside the conditional so nm errors are fatal and remain visible.
        nm_output="$(nm -arch all -ap "$stripped_object")"
        if grep ' OSO ' <<< "$nm_output" > /dev/null; then
            strip -S "$stripped_object"
        fi
        # Apple strip skips linker cleanup for data-only arm64_32 objects (e.g. *_vers.o).
        if [[ " ${target_archs[*]} " = *" arm64_32 "* ]]; then
            cleaned_object="$stripped_object.arm64_32"
            input="$object"
            if [[ "$(xcrun lipo -archs "$object")" != arm64_32 ]]; then
                # ld -r can lose LC_BUILD_VERSION when it selects a slice from a universal input.
                # Give it the thin object so it preserves that object's watchOS deployment target.
                input="$cleaned_object.input"
                xcrun lipo "$object" -thin arm64_32 -output "$input"
            fi
            ld -r -S -keep_private_externs -arch arm64_32 "$input" -o "$cleaned_object"
            if [[ "$input" == "$object" ]]; then
                mv "$cleaned_object" "$stripped_object"
            else
                xcrun lipo "$stripped_object" -replace arm64_32 "$cleaned_object" -output "$stripped_object"
                rm "$input"
            fi
        fi
        stripped_objects+=( "$stripped_object" )
    done
    create_static_library "$staged_static_lib" "${stripped_objects[@]}"
fi

# Publish only after verifying every distributed slice, preserving the debug intermediate.
debug_maps="$(nm -arch all -ap "$staged_static_lib" | LC_ALL=C awk '/ OSO /')"
if [[ -n "$debug_maps" ]]; then
    log_error "Static library still contains debug-map references after stripping: $staged_static_lib"
    printf '%s\n' "$debug_maps" >&2
    exit 1
fi
if [[ "$PRESERVE_OBJECTS" == true ]]; then
    # Unlike prelinked objects, raw compiler outputs carry DWARF sections even
    # when there are no OSO records. Check every architecture for a no-op strip.
    dwarf="$(xcrun otool -arch all -l "$staged_static_lib" | LC_ALL=C awk '
        $1 == "segname" && $2 == "__DWARF" { found = 1 }
        END { print found + 0 }')"
    if [[ "$dwarf" != 0 ]]; then
        log_error "Static library still contains DWARF after stripping: $staged_static_lib"
        exit 1
    fi
fi
mv "$staged_static_lib" "$static_lib"
end_group

# SwiftPM installs objects, but not its interfaces, generated headers or resource bundles.
# Preserve those beside the objects so framework packaging needs only this archive.
build_products="$DERIVED_DATA/Build/Intermediates.noindex/ArchiveIntermediates/$SCHEME/BuildProductsPath/$CONFIGURATION$platform_suffix"
mkdir -p "$archive_path/Products/Swift" "$archive_path/Products/Resources"
for module in "$build_products"/*.swiftmodule; do
    [ -d "$module" ] || continue
    cp -RL "$module" "$archive_path/Products/Swift/"
done
for header in "$generated_maps"/*-Swift.h; do
    [ -f "$header" ] || continue
    cp "$header" "$archive_path/Products/Swift/"
done
for bundle in "$build_products"/*.bundle; do
    [ -d "$bundle" ] || continue
    cp -RL "$bundle" "$archive_path/Products/Resources/"
done

log_info "Static slice built: $static_lib"
log_info "Dynamic-linking intermediate built: $debug_static_lib"
