# SentryObjC Build Process

How `SentryObjC-Static.xcframework` and `SentryObjC-Dynamic.xcframework` are built and distributed. For the wrapper architecture itself, see [SENTRY-OBJC.md](SENTRY-OBJC.md).

## Why a dedicated build pipeline?

The main SDK and SentryObjC both build from the package and use `assemble-xcframework.sh`. The wrapper builds its own slices because it must embed its dependencies behind a pure Objective-C interface.

1. **SPM dependency chain.** The SentryObjC SPM product resolves as `SentryObjC → SentryObjCCompat → SentryObjCInternal`, where `SentryObjCInternal` compiles the full SDK from source. The Xcode project scheme builds `SentryObjC.framework` as a thin shell with `SentryObjCCompat.framework` as an embedded dependency, but does not re-export its symbols — so consumers get linker errors for all `SentryObjC*` wrapper classes.

2. **Single-binary requirement.** The design goal ([SENTRY-OBJC.md §Design Goals](SENTRY-OBJC.md#design-goals)) is a single library to link. Building via SPM and merging all object files into one static library achieves this without framework embedding or re-export flags.

## Build flow

### Local

```
./scripts/build-xcframework-sentryobjc.sh --sdks iphonesimulator
```

`scripts/build-xcframework-sentryobjc.sh` loops over SDKs sequentially:

```
for each SDK:
  scripts/build-static-library.sh
    → xcodebuild archive (via SPM, resolves full dependency chain)
    → find .o files in xcarchive
    → libtool -static → libSentryObjC.a

scripts/assemble-xcframework-sentryobjc.sh
  → assemble-xcframework.sh --library-template ... --headers ...
  → xcodebuild -create-xcframework → SentryObjC-Static.xcframework
```

### CI (release workflow)

Same scripts, but the per-SDK builds run as **parallel GitHub Actions jobs**. The jobs package the public headers from `Sources/SentryObjC/Public/` unchanged, as described in [KSCrash embedding](#kscrash-embedding).

```
build-sentryobjc-slices (parallel per SDK)
  ├─ iphoneos:        build-static-library.sh → upload libSentryObjC.a
  │                   package-framework-slice.sh → upload SentryObjC.framework + dSYM
  ├─ iphonesimulator: (same)
  ├─ macosx:          (same)
  ├─ maccatalyst:     (same)
  └─ ...

assemble-sentryobjc-static-xcframework (single job, depends on all slices)
  → download all libSentryObjC.a artifacts
  → assemble-xcframework-sentryobjc.sh
  → validate + sign + compress
  → upload SentryObjC-Static.xcframework.zip

assemble-sentryobjc-dynamic-xcframework (single job, depends on all slices)
  → download all SentryObjC.framework artifacts
  → assemble-xcframework-sentryobjc.sh
  → validate + sign + compress
  → upload SentryObjC-Dynamic.xcframework.zip
```

## Scripts

| Script                               | Purpose                                                                                             |
| ------------------------------------ | --------------------------------------------------------------------------------------------------- |
| `build-static-library.sh`            | Build one SDK slice: SPM archive → collect `.o` → `libtool -static` → `libSentryObjC.a`             |
| `package-framework-slice.sh`         | Build one SDK slice: `.a` → `swiftc -emit-library` (`--product-type dynamic`) → `.framework` bundle |
| `assemble-xcframework-sentryobjc.sh` | Forward SentryObjC slice paths and headers to the shared `assemble-xcframework.sh` command          |
| `build-xcframework-sentryobjc.sh`    | Local orchestrator: loops over SDKs, calls the above scripts sequentially                           |

## Workflows

| Workflow                                      | Purpose                                                                                            |
| --------------------------------------------- | -------------------------------------------------------------------------------------------------- |
| `build-sentryobjc-slices.yml`                 | CI: builds static + dynamic framework per SDK in parallel                                          |
| `assemble-sentryobjc-static-xcframework.yml`  | CI: downloads static slices, runs `assemble-xcframework-sentryobjc.sh`, validates, signs, uploads  |
| `assemble-sentryobjc-dynamic-xcframework.yml` | CI: downloads pre-built dynamic framework slices, assembles xcframework, validates, signs, uploads |

## How it works

1. **SPM archive.** `xcodebuild archive -workspace <repo-root> -scheme SentryObjC` builds the full SPM dependency chain. Because SPM library products without an explicit type archive as per-target Mach-O object files (not frameworks), the archive contains `.o` files under `Products/`.

2. **Object merging.** `libtool -static` combines all `.o` files from SentryObjC, SentryObjCCompat, and SentryObjCInternal into a single `libSentryObjC.a`. This is why all wrapper class symbols (`SentryObjCSDK`, `SentryObjCBreadcrumb`, etc.) end up in one binary.

3. **Static XCFramework assembly.** `assemble-xcframework.sh --library-template` passes the per-SDK `.a` files and public headers from `Sources/SentryObjC/Public/` to `xcodebuild -create-xcframework`, producing `SentryObjC-Static.xcframework`.

4. **Dynamic re-linking.** `swiftc -emit-library -force_load` re-links each per-SDK `libSentryObjC.a` as a dynamic library. The result is packaged as a `.framework` bundle with headers, modulemap, and Info.plist.

5. **Dynamic XCFramework assembly.** `assemble-xcframework.sh --framework-template` passes the per-SDK `.framework` bundles and available dSYMs to `xcodebuild -create-xcframework`, producing `SentryObjC-Dynamic.xcframework`.

## KSCrash embedding

`scripts/build-xcframework-sentryobjc.sh` builds the SDK locally, for example to debug downstream SDKs. The Release workflow builds the same slices with the per-SDK scripts.

- `Package.swift` always depends on KSCrash, so the KSCrash objects land in the archive products and are merged into `libSentryObjC.a`
- The public headers have no build-mode gates, so they are packaged as they are. Consumers such as bindings generators need no extra defines
- Writes to the `SentryObjC-Static.xcframework` and `SentryObjC-Dynamic.xcframework` paths that downstream build scripts expect

> [!WARNING]
> The dynamic framework exports the embedded KSCrash symbols. They are an implementation detail without packaged headers. Downstream SDKs must not link against them or add a second copy of KSCrash.

## Makefile targets

| Target                                  | Description                                               |
| --------------------------------------- | --------------------------------------------------------- |
| `build-xcframework-sentryobjc SDKS=...` | Build static and dynamic xcframeworks for local debugging |

## Relationship to the generic pipeline

The generic release matrix (`generate_release_matrix.sh` → `build-xcframework-variant.yml`, which runs `build-xcframework-variant-slices.yml` → `assemble-xcframework-variant.yml` once per slice ID) handles the static and dynamic Sentry variants. SentryObjC is **not** in that matrix because it packages its static slices as libraries with public headers. Its parallel jobs use the same assembly command through `assemble-xcframework-sentryobjc.sh`.

`validate-xcframework.sh` checks the shared XCFramework structure, architectures, symbols, and framework plists. SentryObjC static libraries additionally require `validate-xcframework-sentryobjc-static.sh` for debug-map and wrapper-symbol checks. The SentryObjC static build target and CI jobs invoke this explicitly, including release artifact validation and local builds.

The release artifact naming follows the same convention (`xcframework-${{sha}}-sentryobjc-static`, `xcframework-${{sha}}-sentryobjc-dynamic`) so the `job_release` step picks it up via the `xcframework-${{sha}}-*` glob pattern.
