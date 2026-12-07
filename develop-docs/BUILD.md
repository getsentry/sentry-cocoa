# Build Configuration

This document covers the build system and configuration details for the Sentry Cocoa SDK.

### SDK Build Configuration

- XCConfig files in `Sources/Configuration/` for SDK settings; settings should not be modified in pbxproj files

## Native Library Targets

`SentryNativeUtils` contains Objective-C++ utilities only, with no Swift sources or Swift target dependencies. Its C, Objective-C, and C++ headers allow native and Swift consumers to call the utilities without requiring Swift in the library itself.

`SentryNativeUtils` and `SentryProfiling` have shared Xcode build schemes and target settings in `Sources/Configuration/`. SDK builds and package tests build both libraries as dependencies. For standalone builds, use the `--scheme` option of `scripts/sentry-xcodebuild.sh` to select either library. SwiftPM resolves KSCrash `RecordingCore` for `SentryProfiling`. In Xcode, the final SDK links it through `Recording`, so the static SDK contains only one copy. If linking the standalone Xcode profiling archive, the consumer must also link `RecordingCore`.

Tests run through SwiftPM, not Xcode test targets. `make test-native-utils` and `make test-profiling` select their suites across the platform matrix. A focused run uses the existing selectors, for example `make test-macos ONLY_TESTING=SentryNativeUtilsTests`. SwiftPM builds each test target's library dependencies automatically.

## SDK Test Configurations

SDK tests use `Debug`, or `DebugV10` for V10 Xcode project builds. SwiftPM tests also use `Debug`. Debug builds enable testability and SDK test helpers through `DEBUG`; no test traits or separate test configurations are required. Make/CI adds the [package test xcconfig](../Tests/Configuration/SwiftPM.xcconfig) for ABI and diagnostic checks. See [SwiftPM SDK Tests](TEST.md#swiftpm-sdk-tests). Release builds exclude debug/test helpers. Do not explicitly enable `DEBUG` in production builds.

## SwiftPM Test Targets

SwiftPM test targets are separate from published SDK products. The shared `SentrySPM` scheme uses the `SentrySPM_Base` test plan by default. See [SwiftPM SDK Tests](TEST.md#swiftpm-sdk-tests) for local and CI commands and [compiler settings and project parity](TEST.md#compiler-settings-and-project-parity).

## UIKit Linking Control

Some customers would like to not link UIKit for various reasons. Either they simply may not want to use our UIKit functionality, or they actually cannot link to it in certain circumstances, like a File Provider app extension.

There are two build configurations they can use for this: `DebugWithoutUIKit` and `ReleaseWithoutUIKit`, that are essentially the same as `Debug` and `Release` with the following differences:

- They set `CLANG_MODULES_AUTOLINK` to `NO`. This avoids a load command being automatically inserted for any UIKit API that make their way into the type system during compilation of SDK sources.
- `GCC_PREPROCESSOR_DEFINITIONS` has an additional setting `SENTRY_NO_UI_FRAMEWORK=1`. This is now part of the definition of `SENTRY_HAS_UIKIT` in `SentryDefines.h` that is used to conditionally compile out any code that would otherwise use UIKit API and cause UIKit to be automatically linked as described above. There is another macro `SENTRY_UIKIT_AVAILABLE` defined as `SENTRY_HAS_UIKIT` used to be, meaning simply that compilation is targeting a platform where UIKit is available to be used. This is used in headers we deliver in the framework bundle to compile out declarations that rely on UIKit, and their corresponding implementations are switched over `SENTRY_HAS_UIKIT` to either provide the logic for configurations that link UIKit, or to provide a stub delivering a default value (`nil`, `0.0`, `NO` etc) and a warning log for publicly facing things like SentryOptions, or debug log for internal things like SentryDependencyContainer.

SwiftPM consumers use the `NoUIFramework` trait. The [Build workflow](../.github/workflows/build.yml) builds and tests the V10 macOS CLI with that trait and verifies that its executable links neither AppKit nor UIKit.

## Build System Commands

```bash
make build-xcframework-dynamic  # Build SentryV10-Dynamic XCFramework
./scripts/bump-version.sh --version X.Y.Z # Bump version
```

`build-xcframework-slice.sh` passes the complete release architecture list to the SDK and its KSCrash package dependencies. Dynamic builds use the SDK targets' default Mach-O type; a global `MACH_O_TYPE=mh_dylib` override would incorrectly turn package object aggregates into dynamic libraries. Static builds explicitly select `staticlib`.

`assemble-xcframework.sh` accepts per-SDK XCArchives (`--archive-template` and `--scheme`), standalone frameworks (`--framework-template`), or static libraries (`--library-template` and `--headers`). Each template substitutes `SDK_NAME` for each entry in `--sdks`. Standalone slices can use `--output` without a scheme. Assembly fails if the output already exists. See [SentryObjC Build Process](SENTRY-OBJC-BUILD.md) for the SwiftPM slice pipeline and its extra static-library validation.

The [Release workflow](../.github/workflows/release.yml) builds `Sentry`, `Sentry-Dynamic`, their `WithARM64e` variants, and both `SentryObjC` XCFrameworks from the V10 SDK. The `Sentry` slices run [`build-xcframework-v10.sh --slices-only`](../scripts/build-xcframework-v10.sh) with Xcode 26, which archives the `SentryV10` scheme as `Sentry.framework`. `Sentry-WithoutUIKitOrAppKit` still builds the V9 `Sentry` scheme with Xcode 16, because the Xcode project has no V10 configuration without UIKit yet.

### SPM-built SDK frameworks

Build a self-contained XCFramework from SwiftPM sources, with the same names and CPU architectures as the Xcode-project release artifacts. The inner framework remains `Sentry.framework`. Swift binary consumers use `import Sentry`; Objective-C binary consumers use `@import Sentry;`.

| XCFramework                 | Linkage | arm64e slices        |
| --------------------------- | ------- | -------------------- |
| `Sentry`                    | Static  | Non-simulator builds |
| `Sentry-Dynamic`            | Dynamic | None                 |
| `Sentry-Dynamic-WithARM64e` | Dynamic | Non-simulator builds |

```bash
make build-xcframework-spm SDKS=macosx FOR_AGENTS=true
SPM_XCFRAMEWORK_VARIANT=Sentry-Dynamic-WithARM64e make build-xcframework-spm SDKS=macosx FOR_AGENTS=true
```

The [build script](../scripts/build-xcframework-sentry-spm.sh) automatically sets `SDK_V10=1` and the producer-only `SENTRY_BUILD_XCFRAMEWORK=1`. The manifests omit downloaded binary targets and compile the main SDK as module/product `Sentry` with the KSCrash backend. Wrapper and test targets are excluded from this packaging graph; ordinary source builds remain unchanged. This setting is not required by consumers or defined in distributed public headers.

Output: `XCFrameworkBuildPath/SPM/<variant>.xcframework.zip`. The intermediates for each variant are kept under `build/<variant>` in the output directory. See [input preparation](../scripts/prepare-sentry-framework-inputs.sh) for framework assembly details.

The framework ships one privacy manifest, the SDK's [`PrivacyInfo.xcprivacy`](../Sources/Resources/PrivacyInfo.xcprivacy). SwiftPM also emits a resource bundle for each KSCrash target, holding only that target's manifest; these are not packaged. When updating KSCrash, compare its manifests with the SDK's. They declare `NSPrivacyCollectedDataTypeDeviceID`, which the SDK's manifest has never declared.

[`package-framework-slice.sh`](../scripts/package-framework-slice.sh) writes the framework's `Info.plist`, including `UIDeviceFamily` and, for iOS devices, `UIRequiredDeviceCapabilities`. Each slice also records the Xcode version and build, compiler identifier, target platform, and SDK in the same `DT*` keys as an Xcode-built framework. Use these keys to identify the toolchain that produced the SDK, independently of the Xcode version used to build the host app. `BuildMachineOSBuild` is omitted because it describes the build host rather than the toolchain or target.

The [Release workflow](../.github/workflows/release.yml) builds the SwiftPM static `Sentry.xcframework.zip` with the same SDK version and platform list as the Xcode release build. Pull requests use the reduced release matrix; a push to `main` or a release run produces both ZIPs for the full matrix. The SwiftPM ZIP is an **advisory** workflow artifact, not a published release asset. The existing macOS dynamic packaging check is separate from the static comparison.

On pushes and pull requests, both static producers keep the `+<commit SHA>` stamp in `CFBundleVersion` and `CFBundleShortVersionString`. Swift’s `-user-module-version` stays numeric. For example, to validate a ZIP built for `1.2.3-rc.1` from a checkout at another version, pass `--expected-version 1.2.3-rc.1` to `validate-xcframework.sh`; it checks the interfaces for `1.2.3`.

To build the static XCFramework, set `SPM_XCFRAMEWORK_VARIANT=Sentry`. Its release archive uses the Swift optimization level from `SDK.xcconfig`’s `ReleaseV10` configuration (`-Osize`), just like the Xcode static framework. It includes the compiler-generated `.swiftdoc` beside each public `.swiftinterface` so Xcode Quick Help can show the SDK’s documentation. Apps do not need `-ObjC` to retain SDK categories.

For each static producer, CI [links the Swift consumer](../scripts/validate-xcframework-static-consumer.sh) against the downloaded ZIP through `Sentry-Static`. It uses the SDK list from the release matrix, not the contents of the ZIP, so a missing destination fails the check. macOS uses `swift build`; the other destinations use generic Xcode builds without booting simulators. To check a ZIP locally:

```bash
./scripts/validate-xcframework-static-consumer.sh --zip /path/to/Sentry.xcframework.zip --sdks iphoneos,iphonesimulator,macosx
```

The [Objective-C static consumer](../TestApps/SPM-ObjC-Static) uses the `Sentry-Static` product of the [binary distribution package](../distribution/apple-binaries/Package.swift). CI swaps the Xcode-built and SwiftPM-built release zips under that product and checks that Sentry is linked into the executable and its `NSData` category is available.

```bash
swift run --build-system xcode --package-path TestApps/SPM-ObjC-Static SPM-ObjC-Static
```

For the separate `SentryObjC-Static` product in a pure Objective-C app, use the [documented app linker flags](https://docs.sentry.io/platforms/apple/install/swift-package-manager/#sentryobjc-static), as the [iOS Objective-C static sample](../TestApps/iOS-ObjectiveC-Static/App/Configurations/iOS-ObjectiveC-Static.xcconfig) does.

## Public API Generation

> [!NOTE]
> The public API snapshots, including `sdk_api.json`, track SDK v10. SDK v9 is being removed incrementally and is no longer covered by API stability checks.

`make generate-public-api` runs [`update-api.sh`](../scripts/update-api.sh) with Xcode 16. It generates API snapshots: `sdk_api.json` for the Xcode framework, `sdk_api_spm.json` for the [SPM-built framework](#spm-built-sdk-frameworks), and `sdk_api_objc.json` and `sdk_api_objc.diff.json` for the ObjC wrappers and their drift.

The [API stability workflow](../.github/workflows/api-stability.yml) runs the same target and fails if a checked-in snapshot differs from the regenerated API.

Both the Xcode and SwiftPM paths build iPhoneOS XCFrameworks, then use the same extractor on their packaged `Sentry` framework slices. SwiftPM artifacts are built in `DerivedData/API-SPM-V10`. Private SPI interfaces are removed before analysis. The complete generated JSON snapshots are the source of truth: the command fails if the SwiftPM snapshot differs from its Xcode counterpart, including imports, attributes, and nested signatures.

Both builds declare the Swift sampler callback alias. SwiftPM packaging reuses Xcode's `Sentry.h` umbrella and resolves header conditionals with `unifdef`, matching `SentryV10.xcconfig`, without exposing configuration macros or extra public submodules.

## Platform-Specific Build Notes

### visionOS Considerations

- Requires `SWIFT_OBJC_INTEROP_MODE=objcxx` for static framework
- Cannot call C functions directly from Swift with visionOS settings
- Special handling required for mixed Swift/Objective-C code

### SPM Limitations

- This package builds the SDK from source. Pre-built binaries are published as GitHub release assets and distributed through SPM by [sentry-apple-binaries](https://github.com/getsentry/sentry-apple-binaries)
- Use the `NoUIFramework` trait for source builds without UIKit/AppKit linkage

## Crash Handling

The source SDK uses KSCrash with or without `SDK_V10`. The previously bundled SentryCrash recorder and its adapters, headers, targets and tests have been removed. SDK-side compatibility interfaces remain, including `SentryCrashExceptionApplication`, the Unity C++ handoff, scope sync, report conversion and stack mapping. That might change until the release of V10.

> [!NOTE]
> Existing published binary products are not rebuilt by changing the source checkout. See [decision 40](DECISIONS.md#40-develop-v10-on-main-then-branch-off-v9) for the release boundary.

### SwiftPM package

The package manifests are V10-only. They expose the `Sentry` source product, whose Swift module is also `Sentry`. They do not read the `SDK_V10` environment variable or define `SDK_V10`, because no source checks it. KSCrash dependencies are unconditional. There is no backend-version trait. Decision [41](DECISIONS.md#41-select-swiftpm-v10-through-the-environment-only) records the earlier environment-based selection.

Do not use `canImport` to select a module name: cached modules can survive mode switches.

Source-based test apps use V10 product references and app compiler definitions in their checked-in XcodeGen specs. Use `make xcode` to generate projects and open Xcode with the package graph. Binary-distribution validation and CrashE2E retain their separate generation coverage.

### Build and test coverage

The standard SDK and V10 development workflows build and test KSCrash on the supported platforms. The V10 build workflow also packages static/dynamic SDK and Objective-C wrapper products, builds generated source consumers, and runs CLI subprocess and NoUI linkage checks. Packaging targets use the shared XCFramework validators; Objective-C static libraries additionally use the wrapper-specific static integration check.

Use the existing [SDK tests](TEST.md), [CrashE2E](../TestApps/CrashE2E/README.md), and [SentryObjC build targets](SENTRY-OBJC-BUILD.md) to validate behavior and distributed artifacts. The retired recorder's source/empty-object migration checks are no longer part of SDK builds or CI.
