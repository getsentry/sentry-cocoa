# Build Configuration

This document covers the build system and configuration details for the Sentry Cocoa SDK.

### SDK Build Configuration

The SDK and Objective-C wrapper build from the root `Package*.swift` manifests. Use `make build-<platform>` and `make build-objc-<platform>` from the command line.

SDK and wrapper builds, package tests, `make analyze`, and the CodeQL Release build share [SentryDiagnostics.xcconfig](../Tests/Configuration/SentryDiagnostics.xcconfig). They treat warnings as errors for Sentry, except for nullability warnings in `SentryNativeUtils`, `SentryProfiling`, and `SentryObjC`. Dependencies keep their own warning settings. `make analyze` uses Release with Objective-C assertions disabled, matching the shipped XCFrameworks.

## Native Library Targets

`SentryNativeUtils` contains Objective-C++ utilities only, with no Swift sources or Swift target dependencies. Its C, Objective-C, and C++ headers allow native and Swift consumers to call the utilities without requiring Swift in the library itself.

SDK builds and package tests build both libraries as dependencies. SwiftPM resolves KSCrash `RecordingCore` for `SentryProfiling`. To build either target on your Mac, run:

```sh
swift build --target SentryNativeUtils
swift build --target SentryProfiling
```

Tests run through SwiftPM, not Xcode test targets. `make test-native-utils` and `make test-profiling` select their suites across the platform matrix. A focused run uses the existing selectors, for example `make test-macos ONLY_TESTING=SentryNativeUtilsTests`. SwiftPM builds each test target's library dependencies automatically.

## SDK Test Configurations

SDK tests use the package’s `Debug` configuration. Debug builds enable testability and SDK test helpers through `DEBUG`; no test traits or separate test configurations are required. Make and CI use [SentryTests.xcconfig](../Tests/Configuration/SentryTests.xcconfig) to add ABI checks and atomic coverage counters to the shared diagnostics. See [SwiftPM SDK Tests](TEST.md#swiftpm-sdk-tests). Release builds exclude debug/test helpers. Do not explicitly enable `DEBUG` in production builds.

## SwiftPM Test Targets

SwiftPM test targets are separate from published SDK products. The shared `SentrySPM` scheme uses the `SentrySPM_Base` test plan by default. See [SwiftPM SDK Tests](TEST.md#swiftpm-sdk-tests) for local and CI commands and [package test compiler settings](TEST.md#package-test-compiler-settings).

## UIKit Linking Control

Some customers would like to not link UIKit for various reasons. Either they simply may not want to use our UIKit functionality, or they actually cannot link to it in certain circumstances, like a File Provider app extension.

There are two build configurations they can use for this: `DebugWithoutUIKit` and `ReleaseWithoutUIKit`, that are essentially the same as `Debug` and `Release` with the following differences:

- They set `CLANG_MODULES_AUTOLINK` to `NO`. This avoids a load command being automatically inserted for any UIKit API that make their way into the type system during compilation of SDK sources.
- `GCC_PREPROCESSOR_DEFINITIONS` has an additional setting `SENTRY_NO_UI_FRAMEWORK=1`. This is now part of the definition of `SENTRY_HAS_UIKIT` in `SentryDefines.h` that is used to conditionally compile out any code that would otherwise use UIKit API and cause UIKit to be automatically linked as described above. There is another macro `SENTRY_UIKIT_AVAILABLE` defined as `SENTRY_HAS_UIKIT` used to be, meaning simply that compilation is targeting a platform where UIKit is available to be used. This is used in headers we deliver in the framework bundle to compile out declarations that rely on UIKit, and their corresponding implementations are switched over `SENTRY_HAS_UIKIT` to either provide the logic for configurations that link UIKit, or to provide a stub delivering a default value (`nil`, `0.0`, `NO` etc) and a warning log for publicly facing things like SentryOptions, or debug log for internal things like SentryDependencyContainer.

SwiftPM consumers use the `NoUIFramework` trait. The [Build workflow](../.github/workflows/build.yml) builds and tests the V10 macOS CLI with that trait and verifies that its executable links neither AppKit nor UIKit.

## Build System Commands

```bash
make build-xcframework-dynamic  # Build the Sentry-Dynamic XCFramework
./scripts/bump-version.sh --version X.Y.Z # Bump version
```

`assemble-xcframework.sh` accepts per-SDK XCArchives (`--archive-template` and `--scheme`), standalone frameworks (`--framework-template`), or static libraries (`--library-template` and `--headers`). Each template substitutes `SDK_NAME` for each entry in `--sdks`. Standalone slices can use `--output` without a scheme. Assembly fails if the output already exists. See [SentryObjC Build Process](SENTRY-OBJC-BUILD.md) for the wrapper's slice pipeline and its extra static-library validation.

The [Release workflow](../.github/workflows/release.yml) builds the `Sentry` variants below and both `SentryObjC` XCFrameworks in parallel with Xcode 26's toolchain.

### SDK XCFrameworks

The inner framework remains `Sentry.framework`. Swift binary consumers use `import Sentry`; Objective-C binary consumers use `@import Sentry;`.

| XCFramework                 | Linkage | arm64e slices        |
| --------------------------- | ------- | -------------------- |
| `Sentry`                    | Static  | Non-simulator builds |
| `Sentry-Dynamic`            | Dynamic | None                 |
| `Sentry-Dynamic-WithARM64e` | Dynamic | Non-simulator builds |

```bash
make build-xcframework SDKS=macosx FOR_AGENTS=true
XCFRAMEWORK_VARIANT=Sentry-Dynamic-WithARM64e make build-xcframework SDKS=macosx FOR_AGENTS=true
```

The [build script](../scripts/build-xcframework-sentry.sh) automatically sets the producer-only `SENTRY_BUILD_XCFRAMEWORK=1`. The manifests omit downloaded binary targets and compile the main SDK as module/product `Sentry` with the KSCrash backend. Wrapper and test targets are excluded from this packaging graph; ordinary source builds remain unchanged. This setting is not required by consumers or defined in distributed public headers.

Output: `XCFrameworkBuildPath/<variant>.xcframework.zip`. The intermediates for each variant are kept under `build/<variant>` in the output directory. Both linkage types use the SDK's release Swift optimization setting, ship a `.swiftdoc` for every public Swift interface, and retain the CI commit stamp in both bundle version keys on non-release builds. See [input preparation](../scripts/prepare-sentry-framework-inputs.sh) for framework assembly details.

The framework ships one privacy manifest, the SDK's [`PrivacyInfo.xcprivacy`](../Sources/Resources/PrivacyInfo.xcprivacy). SwiftPM also emits a resource bundle for each KSCrash target, holding only that target's manifest; these are not packaged. When updating KSCrash, compare its manifests with the SDK's. They declare `NSPrivacyCollectedDataTypeDeviceID`, which the SDK's manifest has never declared.

[`package-framework-slice.sh`](../scripts/package-framework-slice.sh) writes the framework's `Info.plist`, including `UIDeviceFamily` and, for iOS devices, `UIRequiredDeviceCapabilities`. Each slice also records the Xcode version and build, compiler identifier, target platform, and SDK in the same `DT*` keys as an Xcode-built framework. Use these keys to identify the toolchain that produced the SDK, independently of the Xcode version used to build the host app. `BuildMachineOSBuild` is omitted because it describes the build host rather than the toolchain or target.

The [release workflow](../.github/workflows/release.yml) links the [Swift consumer](../TestApps/SPM-Swift-Static) against the shipping ZIP for every expected destination. Apps do not need `-ObjC` to retain SDK categories. To check a ZIP locally:

```bash
./scripts/validate-xcframework-static-consumer.sh --zip /path/to/Sentry.xcframework.zip --sdks iphoneos,iphonesimulator,macosx
```

The [Objective-C static consumer](../TestApps/SPM-ObjC-Static) uses the `Sentry-Static` product of the [binary distribution package](../distribution/apple-binaries/Package.swift). CI uses the release ZIP under that product and checks that Sentry is linked into the executable and its `NSData` category is available.

```bash
swift run --build-system xcode --package-path TestApps/SPM-ObjC-Static SPM-ObjC-Static
```

For the separate `SentryObjC-Static` product in a pure Objective-C app, use the [documented app linker flags](https://docs.sentry.io/platforms/apple/install/swift-package-manager/#sentryobjc-static), as the [iOS Objective-C static sample](../TestApps/iOS-ObjectiveC-Static/App/Configurations/iOS-ObjectiveC-Static.xcconfig) does.

## Public API Generation

> [!NOTE]
> The public API snapshots, including `sdk_api.json`, track SDK v10. SDK v9 is being removed incrementally and is no longer covered by API stability checks.

`make generate-public-api` uses Xcode 16's API digester on the static `Sentry.xcframework` to generate `sdk_api.json`. The [script](../scripts/update-api.sh) also checks the Objective-C wrapper headers against the Swift implementation.

The [API stability workflow](../.github/workflows/api-stability.yml) runs the same target and fails if a checked-in snapshot differs from the regenerated API.

The extractor reads the iPhoneOS slice from `DerivedData/API`, excluding private SPI interfaces. It does not build the SDK Xcode project.

## Platform-Specific Build Notes

### visionOS Considerations

- Requires `SWIFT_OBJC_INTEROP_MODE=objcxx` for static framework
- Cannot call C functions directly from Swift with visionOS settings
- Special handling required for mixed Swift/Objective-C code

### SPM Limitations

- This package builds the SDK from source. Pre-built binaries are published as GitHub release assets and distributed through SPM by [sentry-apple-binaries](https://github.com/getsentry/sentry-apple-binaries)
- Use the `NoUIFramework` trait for source builds without UIKit/AppKit linkage

## Crash Handling

The source SDK always uses KSCrash. The previously bundled SentryCrash recorder and its adapters, headers, targets and tests have been removed. SDK-side compatibility interfaces remain, including `SentryCrashExceptionApplication`, the Unity C++ handoff, scope sync, report conversion and stack mapping. That might change until the release of V10.

> [!NOTE]
> Existing published binary products are not rebuilt by changing the source checkout. See [decision 40](DECISIONS.md#40-develop-v10-on-main-then-branch-off-v9) for the release boundary.

### SwiftPM package

The package manifests are V10-only. They expose the `Sentry` source product, whose Swift module is also `Sentry`. They do not read a backend-version environment variable or define one, because no source checks it. KSCrash dependencies are unconditional. There is no backend-version trait. Decision [41](DECISIONS.md#41-select-swiftpm-v10-through-the-environment-only) records the earlier environment-based selection.

Do not use `canImport` to select a module name: cached modules can survive mode switches.

Source-based test apps use V10 product references and app compiler definitions in their checked-in XcodeGen specs. Generate an app project with `make xcode-ci-<name>` and open it directly in Xcode. Binary-distribution validation and CrashE2E retain their separate generation coverage.

### Build and test coverage

The standard SDK and V10 development workflows build and test KSCrash on the supported platforms. The V10 build workflow also packages static/dynamic SDK and Objective-C wrapper products, builds generated source consumers, and runs CLI subprocess and NoUI linkage checks. Packaging targets use the shared XCFramework validators; Objective-C static libraries additionally use the wrapper-specific static integration check.

Use the existing [SDK tests](TEST.md), [CrashE2E](../TestApps/CrashE2E/README.md), and [SentryObjC build targets](SENTRY-OBJC-BUILD.md) to validate behavior and distributed artifacts. The retired recorder's source/empty-object migration checks are no longer part of SDK builds or CI.
