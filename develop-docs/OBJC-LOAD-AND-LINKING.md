# Objective-C +load, Linking, and Build Configuration

> [!NOTE]
> This document has been co-written with Cursor's AI.
> It has been reviewed by human maintainers for quality standards and accuracy, but may contain errors.

This document explains how the Objective-C `+load` mechanism interacts with the SDK's different distribution formats, build configurations, and preprocessor guards. Understanding these interactions is essential for diagnosing issues that only appear in specific build or distribution scenarios.

## Background: Objective-C +load

The Objective-C runtime automatically calls `+load` on every class that implements it, as soon as the binary image containing that class is mapped into the process. This happens before `main()` runs and before any `SentrySDK.start` call. The runtime discovers classes with `+load` via the `__objc_nlclslist` (non-lazy class list) section in the Mach-O binary.

The SDK uses `+load` in several classes for early initialization:

| Class                                     | Purpose                                                                    |
| ----------------------------------------- | -------------------------------------------------------------------------- |
| `SentrySDKInternal`                       | Starts app launch profiling via `SentryLaunchProfiling.startLaunchProfile` |
| `SentryAppStartTrackerHelper`             | Captures runtime init timestamp and checks prewarm status                  |
| `SentrySysctlObjC`                        | Captures runtime init timestamp for launch profiles                        |
| `SentryCrashDefaultMachineContextWrapper` | Captures main thread ID                                                    |

Because `+load` runs before any SDK configuration, there is no way for the user to control or suppress it via `SentryOptions` or log level settings.

## SDK Distribution Formats

The SDK ships in two primary forms, each with different implications for `+load` behavior:

### Pre-built XCFramework

Published as a release asset on GitHub Releases and distributed through SPM by [sentry-apple-binaries](https://github.com/getsentry/sentry-apple-binaries). This repository's `Package.swift` does not declare binary targets.

This XCFramework is compiled in **Release mode**, without `DEBUG` or internal UI-test support. The launch-profiling `+load` method calls `SentryLaunchProfiling.startLaunchProfile` without the test-environment guard.

### Source-built SPM (`Sentry` product)

Defined in `Package.swift` as a chain of source targets (`SentryObjCInternal` -> `Sentry` -> `_SentryPrivate` -> `SentryHeaders`):

```swift
products.append(.library(name: "Sentry", targets: ["SentryObjCInternal"]))
```

This target is compiled from source by SPM as part of the consumer's build. The build configuration depends on how the consumer invokes `swift build`:

| Command                        | Configuration | `DEBUG` defined? |
| ------------------------------ | ------------- | ---------------- |
| `swift build`                  | Debug         | Yes              |
| `swift build -c release`       | Release       | No               |
| Xcode Debug scheme             | Debug         | Yes              |
| Xcode Release scheme / Archive | Release       | No               |

## The Test Guard in SentrySDKInternal +load

`SentrySDKInternal` owns the launch profiling hook. Keeping the hook in the SDK entry-point object file ensures static links retain it when they link SDK entry points.

In Debug builds or builds with internal UI-test support, its `+load` method skips launch profiling during XCTest execution unless the SDK UI-test environment marker is present:

```objc
+ (void)load
{
#if defined(DEBUG) || defined(SENTRY_UI_TEST_SUPPORT) // Test support.
    NSDictionary<NSString *, NSString *> *environment = NSProcessInfo.processInfo.environment;
    if (environment[@"XCTestConfigurationFilePath"] != nil
        && environment[@"--io.sentry.ui-test.test-name"] == nil) {
        return;  // Early return: launch profiling is skipped in unit tests
    }
    // ... wipe-data handling for UI tests ...
#endif

    [SentryLaunchProfiling startLaunchProfile];
}
```

Ordinary Debug consumers reach `SentryLaunchProfiling.startLaunchProfile` without an internal UI-test marker. The early return requires XCTest's `XCTestConfigurationFilePath` environment variable. A Release build without internal UI-test support calls `SentryLaunchProfiling.startLaunchProfile` without checking the test environment.

| Scenario                                                                        | Launch profiling runs? |
| ------------------------------------------------------------------------------- | ---------------------- |
| Pre-built XCFramework, any build config                                         | Yes                    |
| Source-built `Sentry`, consumer Debug build without the UI-test marker          | Yes                    |
| Source-built `Sentry`, consumer Release build / archive without UI-test support | Yes                    |
| Source-built `Sentry`, SDK unit tests                                           | No                     |
| Source-built `Sentry`, SDK UI tests (with `--io.sentry.ui-test.test-name` env)  | Yes                    |

## Verifying +load Behavior

Build the source-linked CLI sample in Release mode from the repository root:

```bash
swift build --package-path TestApps/macOS-CLI -c release --product cli-with-spm
```

The following captures are from an arm64 macOS build. Symbol addresses and process IDs vary between builds and runs.

### Listing classes with +load

Use `nm` to find all classes that implement `+load`:

```bash
nm TestApps/macOS-CLI/.build/release/cli-with-spm | grep '+\[.*load\]'
```

```text
000000010079aa10 t +[SentryCrashDefaultMachineContextWrapper load]
0000000100637d34 t +[SentrySDKInternal load]
000000010063f7a8 t +[SentrySysctlObjC load]
```

The output must include `+[SentrySDKInternal load]`.

### Confirming +load execution at runtime

Set the `OBJC_PRINT_LOAD_METHODS` environment variable to trace which `+load` methods the runtime invokes:

```bash
OBJC_PRINT_LOAD_METHODS=YES TestApps/macOS-CLI/.build/release/cli-with-spm 2>&1 | grep -i 'sentry'
```

```text
objc[43377]: LOAD: class 'SentrySDKInternal' scheduled for +load
objc[43377]: LOAD: class 'SentrySysctlObjC' scheduled for +load
objc[43377]: LOAD: class 'SentryCrashDefaultMachineContextWrapper' scheduled for +load
objc[43377]: LOAD: +[SentrySDKInternal load]
objc[43377]: LOAD: +[SentrySysctlObjC load]
objc[43377]: LOAD: +[SentryCrashDefaultMachineContextWrapper load]
```

The runtime trace must include `+[SentrySDKInternal load]`.

### Inspecting compiled code paths

Inspect the SDK-owned hook with:

```bash
objdump -d --disassemble-symbols="+[SentrySDKInternal load]" TestApps/macOS-CLI/.build/release/cli-with-spm
```

Release builds without internal UI-test support compile out the test guard and call `SentryLaunchProfiling.startLaunchProfile` directly. Debug builds and builds with internal UI-test support include the environment lookup, early return, and UI-test wipe-data handling.

## Implications for Issue Investigation

When investigating bugs related to app launch behavior, keep in mind:

1. Both pre-built Release XCFrameworks and source-built Debug SDKs support launch profiling without internal test markers. Debug builds suppress it only during XCTest execution without the UI-test marker. Check the process environment when investigating test-specific launch behavior.
2. The `+load` methods run before `SentrySDK.start`, so `SentryOptions.debug` and `SentryOptions.diagnosticLevel` have no effect on log output from these early code paths. Error messages printed during `+load` cannot be suppressed by SDK configuration.
3. The `DYLD_PRINT_INITIALIZERS` environment variable shows C/C++ initializers but does not cover Objective-C `+load` calls. Use `OBJC_PRINT_LOAD_METHODS` instead.
