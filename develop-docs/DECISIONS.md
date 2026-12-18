# Decision Log

## Table of Contents

- [1. Not capturing screenshots for crashes](#1-not-capturing-screenshots-for-crashes)
- [2. Adding Swift code in the project](#2-adding-swift-code-in-the-project)
- [3. Manually installing iOS 12 simulators](#3-manually-installing-ios-12-simulators)
- [4. Custom SentryHttpStatusCodeRange type instead of NSRange](#4-custom-sentryhttpstatuscoderange-type-instead-of-nsrange)
- [5. Writing breadcrumbs to disk in the main thread](#5-writing-breadcrumbs-to-disk-in-the-main-thread)
- [6. Bump min Xcode version to 13](#6-bump-min-xcode-version-to-13)
- [7. Remove the permissions feature](#7-remove-the-permissions-feature)
- [8. Rename master to main](#8-rename-master-to-main)
- [9. SentrySwiftUI version](#9-sentryswiftui-version)
- [10. Usage of `__has_include`](#10-usage-of-__has_include)
- [11. Tracking package managers](#11-tracking-package-managers)
- [12. Remove running unit tests on iOS 12 simulators](#12-remove-running-unit-tests-on-ios-12-simulators)
- [13. Remove integration tests from CI](#13-remove-integration-tests-from-ci)
- [14. Async SDK init on main thread](#14-async-sdk-init-on-main-thread)
- [15. Dependency Injection Strategy](#15-dependency-injection-strategy)
- [16. Move UI tests from SauceLabs to GH action simulators](#16-move-ui-tests-from-saucelabs-to-gh-action-simulators)
- [17. Removing SentryPrivate](#17-removing-sentryprivate)
- [18. Enabling C++/Objective-c++ interoperability for visionOS](#18-enabling-cobjective-c-interoperability-for-visionos)
- [19. Deserializing Events](#19-deserializing-events)
- [20. Platform version support](#20-platform-version-support)
- [21. Use preinstalled GH actions simulators](#21-use-preinstalled-gh-actions-simulators)
- [22. Do not use Swift String constants in ObjC code](#22-do-not-use-swift-string-constants-in-objc-code)
- [23. Decodable conformances to ObjC types](#23-decodable-conformances-to-objc-types)
- [24. v9](#24-v9)
- [25. v8 Branch](#25-v8-branch)
- [26. Remove iOS 16 support](#26-remove-ios-16-support)
- [27. No local symbolication of crashes](#27-no-local-symbolication-of-crashes)
- [28. swift-log dependency removal](#28-swift-log-dependency-removal)
- [29. Change macOS deployment target to 10.14](#29-change-macos-deployment-target-to-1014)
- [30. Deprecate Carthage Support](#30-deprecate-carthage-support)
- [31. 3rd Party Library Integrations](#31-3rd-party-library-integrations)
- [32. Remove HybridSDK target](#32-remove-hybridsdk-target)
- [33. `SentryCrashBinaryImageCache` initializes off the main thread](#33-sentrycrashbinaryimagecache-initializes-off-the-main-thread)
- [34. Session Replay Network Details: Body Capture Strategy](#34-session-replay-network-details-body-capture-strategy)
- [35. KSCrash Migration Strategy: Dual Integrations on `main`](#35-kscrash-migration-strategy-dual-integrations-on-main)
- [36. Breadcrumb persistence durability and caller latency](#36-breadcrumb-persistence-durability-and-caller-latency)
- [37. Strip DWARF from prebuilt SentryObjC static binaries](#37-strip-dwarf-from-prebuilt-sentryobjc-static-binaries)
- [38. Keep opt-out flags free of deprecation warnings](#38-keep-opt-out-flags-free-of-deprecation-warnings)
- [39. Native SwiftPM test plans](#39-native-swiftpm-test-plans)
- [40. Develop V10 on main, then branch off V9](#40-develop-v10-on-main-then-branch-off-v9)
- [41. Select SwiftPM V10 through the environment only](#41-select-swiftpm-v10-through-the-environment-only)
- [42. Crash handler and MetricKit as parallel event sources](#42-crash-handler-and-metrickit-as-parallel-event-sources)
- [43. Compile SDK test support under `DEBUG`](#43-compile-sdk-test-support-under-debug)
- [44. v9.x Branch](#44-v9x-branch)
- [45. Use KSCrash RecordingCore for profiler memory checks](#45-use-kscrash-recordingcore-for-profiler-memory-checks)
- [46. Do not namespace the KSCrash dependency](#46-do-not-namespace-the-kscrash-dependency)
- [47. Use Renovate for dependency updates](#47-use-renovate-for-dependency-updates)
- [48. Track pinned tools and dependencies with Renovate custom managers](#48-track-pinned-tools-and-dependencies-with-renovate-custom-managers)
- [49. Build V10 XCFrameworks from the Swift package](#49-build-v10-xcframeworks-from-the-swift-package)
- [50. Remove the SDK Xcode project](#50-remove-the-sdk-xcode-project)

---

## 1. Not capturing screenshots for crashes

Date: April 21st 2022
Contributors: @philipphofmann, @brustolin

We decided against capturing screenshots for crashes because we must only call [async-safe functions](https://man7.org/linux/man-pages/man7/signal-safety.7.html) in signal handlers. Capturing a screenshot requires Objcetive-C code, which is not async safe.
We could create the crash report first, write it to disk and then call Objective-C to get the screenshot. The outcome in such a scenario would be undefined, potentially breaking other signal handlers. We decided against this approach because we don't want to break the contract of signal handlers only calling async-safe functions.

Related links:

- https://github.com/getsentry/sentry-cocoa/pull/1751

## 2. Adding Swift code in the project

Date: October 1st 2022
Contributors: @brustolin

A Sentry SDK started to be [written in Swift once,](https://github.com/getsentry/raven-swift) but due to ABI not being stable at that time, it got dropped. Since then Swift 5.0 landed and we got ABI stability. We’ve considered adding Swift to our sentry.cocoa SDK since then, but because of some of the trade offs, we’ve postponed that decision.
This changed with our goal to better support SwiftUI. It’s growing in popularity and we need to write code in Swift in order to support it.
SwiftUI support will be available through an additional library, but to support it, we need to be able to demangle Swift class names in Sentry SDK, which can be done by using Swift API.
Since we support SPM, and SPM doesn't support multi-language projects, we need to create two different targets, one with Swift and another with Objective-C code. Because of that, our swift code needs to be public, so we're creating a second module called SentryPrivate, where all swift code will be, and we need an extra cocoapod library.
With this approach, classes from SentryPrivate will not be available when users import Sentry.
We don't mind breaking changes in SentryPrivate, because this is not meant to be use by the user, we going to point this out in the docs.

## 3. Manually installing iOS 12 simulators <a name="ios-12-simulators"></a>

Date: October 21st 2022
Contributors: @philipphofmann

We reverted this decision with [remove running unit tests on iOS 12 simulators](#remove-ios-12-simulators).

GH actions will remove the macOS-10.15 image, which contains an iOS 12 simulator on 12/1/22; see https://github.com/actions/runner-images/issues/5583.
Neither the [macOS-11](https://github.com/actions/runner-images/blob/main/images/macos/macos-11-Readme.md#installed-sdks) nor the
[macOS-12](https://github.com/actions/runner-images/blob/main/images/macos/macos-12-Readme.md#installed-sdks) image contains an iOS 12 simulator. GH
[concluded](https://github.com/actions/runner-images/issues/551#issuecomment-788822538) to not add more pre-installed simulators. SauceLabs doesn't
support running unit tests and adding another cloud solution as Firebase TestLab would increase the complexity of CI. Not running the unit tests on
iOS 12 opens a risk of introducing bugs, which has already happened in the past, especially with swizzling. Therefore, we give manually installing
the iOS 12 simulator a try.

Related to [GH-2218](https://github.com/getsentry/sentry-cocoa/issues/2218)

## 4. Custom SentryHttpStatusCodeRange type instead of NSRange

Date: October 24th 2022
Contributors: @marandaneto, @brustolin and @philipphofmann

We decided not to use the `NSRange` type for the `failedRequestStatusCodes` property of the `SentryNetworkTracker` class because it's not compatible with the specification, which requires the type to be a range of `from` -> `to` integers. The `NSRange` type is a range of `location` -> `length` integers. We decided to use a custom type instead of `NSRange` to avoid confusion. The custom type is called `SentryHttpStatusCodeRange`.

## 5. Writing breadcrumbs to disk in the main thread

Date: November 15, 2022
Contributors: @kevinrenskers, @brustolin and @philipphofmann

For the benefit of OOM crashes, we write breadcrumbs to disk; see https://github.com/getsentry/sentry-cocoa/pull/2347. We have decided to do this in the main thread to ensure we're not missing out on any breadcrumbs. It's mainly the last breadcrumb(s) that are important to figure out what is causing an OOM. And since we're only appending to an open file stream, the overhead is acceptable compared to the benefit of having accurate breadcrumbs.

## 6. Bump min Xcode version to 13

Date: December 5th, 2022
Contributors: @philipphofmann, @kevinrenskers

With adding the [MetricKit integration](https://github.com/getsentry/sentry-cocoa/issues/1661), we need to bump the min Xcode version to 13,
as MetricKit is unavailable on previous Xcode versions. As Xcode 12 doesn't run on macOS 12, and the current Xcode version is 14, we are OK
with that change. With that change, we also have to drop support for
[building platform-specific framework bundles](https://github.com/Carthage/Carthage/tree/a91d086ceaffef65c4a4a761108f3f32c519940c#building-platform-specific-framework-bundles-default-for-xcode-11-and-below)
with Carthage, which was the default for Xcode 11 and below, because the
[workaround](https://github.com/Carthage/Carthage/blob/a91d086ceaffef65c4a4a761108f3f32c519940c/Documentation/Xcode12Workaround.md) for creating a
platform-specific framework bundles only works with Xcode 12.
Carthage has encouraged its users [to use XCFrameworks](https://github.com/Carthage/Carthage/tree/a91d086ceaffef65c4a4a761108f3f32c519940c#getting-started)
since version 0.37.0, released in January 2021. Therefore, it's acceptable to use XCFrameworks for Carthage users.

## 7. Remove the permissions feature

Date: December 14, 2022
Contributors: @kevinrenskers, @philipphofmann

We [removed](https://github.com/getsentry/sentry-cocoa/pull/2529) the permissions feature that we added in [7.24.0](https://github.com/getsentry/sentry-cocoa/releases/tag/7.24.0). Multiple people reported getting denied in app review because of permission access without the corresponding Info.plist entry: see [#2528](https://github.com/getsentry/sentry-cocoa/issues/2528) and [2065](https://github.com/getsentry/sentry-cocoa/issues/2065).

## 8. Rename master to main

Date: January 16th, 2023
Contributors: @kahest, @brustolin and @philipphofmann

With 8.0.0, we rename the default branch from `master` to `main`. We will keep the `master` branch for backwards compatibility for package managers pointing to the `master` branch.

## 9. SentrySwiftUI version

Date: January 18th, 2023
Contributors: @brustolin and @philipphofmann

We release experimental SentrySwiftUI cocoa package with the version 8.0.0 because all podspecs file in a repo need to have the same version.

## 10. Usage of `__has_include`

Date: March 20th, 2023
Contributors: @brustolin, @philipphofmann

Some private headers add a dependency of a public header, when those private headers are used in a test app project, or referenced from a hybrid SDK, it is treated as part of the project using it, therefore, if it points to a header that is not part of said project, a compilation error will occur. To solve this we make use of `__has_include` to try to point to the SDK version of the header, or to fallback to the direct reference when compiling the SDK.

## 11. Tracking package managers

Date: March 29th, 2023
Contributors: @brustolin, @armcknight, @philipphofmann

To be able to identify the package manager(PM) being used by the user, we need that the PM identify itself.
Luckily all of the 3 PMs we support do this in some way, mostly by exposing a compiler directive (SPM, COCOA)
or a build setting (CARTHAGE). With this information we can create a conditional compilation that injects the name of
the PM. You can find this in `SentrySDKInfo.m`.

## 12. Remove running unit tests on iOS 12 simulators <a name="remove-ios-12-simulators"></a>

Date: April 12th 2023
Contributors: @philipphofmann

We use [`xcode-install`](https://github.com/xcpretty/xcode-install) to install some older iOS simulators for test runs [here](https://github.com/getsentry/sentry-cocoa/blob/ff5c1d83bf601bbcd0f5f1070c3abf05310881bd/.github/workflows/test.yml#L174) and [here](https://github.com/getsentry/sentry-cocoa/blob/ff5c1d83bf601bbcd0f5f1070c3abf05310881bd/.github/workflows/test.yml#L343). That project is being sunset, so we would have to find an alternative.

Installing the simulator can take up to 15 minutes, so the current solution slows CI and sometimes leads to timeouts.
We want our CI to be fast and reliable. Instead of running the unit tests on iOS 12, we run UI tests on an iPhone with iOS 12,
which reduces the risk of breaking users on iOS 12. Our unit tests should primarily focus on business logic and shouldn't depend
on specific iOS versions. If we have functionality that risks breaking on older iOS versions, we should write UI tests instead.
For the swizzling of UIViewControllers and NSURLSession, we have UI tests running on iOS 12. Therefore, dropping running unit
tests on iOS 12 simulators is acceptable. This decision reverts [manually installing iOS 12 simulators](#ios-12-simulators).

Related to [GH-2862](https://github.com/getsentry/sentry-cocoa/issues/2862) and

## 13. Remove integration tests from CI <a name="remove-integration-tests-from-ci"></a>

Date: April 17th 2023
Contributors: @brustolin @philipphofmann

Both Alamofire and Home Assistance integration tests are no longer reliable as they keep failing and causing more problems than adding value.
These tests used to work for a while, and we know that the Sentry SDK was not breaking these projects.
Therefore, we have decided to remove the tests and add some key files to our list of risk files.
This way, if these files are changed, we will be reminded to test the changes with other projects.
Additionally, two new 'make' commands(test-alamofire, test-homekit) are being added to the project to assist in testing the Sentry SDK in third-party projects.

Related to [GH-2916](https://github.com/getsentry/sentry-cocoa/pull/2916)

## 14. Async SDK init on main thread

Date: October 11th 2023
Contributors: @philipphofmann, @brustolin

We decided to initialize the SDK on the main thread async when being initialized from a background thread.
We accept the tradeoff that the SDK might not be fully initialized directly after initializing it on a background
thread because scheduling the init synchronously on the main thread could lead to deadlocks, such as https://github.com/getsentry/sentry-cocoa/issues/3277.

Related links:

- https://github.com/getsentry/sentry-cocoa/pull/3291

## 15. Dependency Injection Strategy

Date: November 10th 2023
Contributors: @philipphofmann, @armcknight

Internal classes should ask for all dependencies via their constructor to improve testability.
Public classes should use constructor only asking for a minimal set of public classes and use the
`SentryDependencyContainer`` for resolving internal dependencies. They can and should use an
internal constructor asking for all dependencies like internal classes to improve testability.
A good example of a public class is [SentryClient](https://github.com/getsentry/sentry-cocoa/blob/e89dc54f3fd0c7ad010d9a6c7cb02ac178f3fc33/Sources/Sentry/Public/SentryClient.h#L15-L20),
and for an internal one [SentryTransport](https://github.com/getsentry/sentry-cocoa/blob/e89dc54f3fd0c7ad010d9a6c7cb02ac178f3fc33/Sources/Sentry/include/SentryHttpTransport.h).

Related links:

- [GH PR discussion](https://github.com/getsentry/sentry-cocoa/pull/3246#discussion_r1385134001)

## 16. Move UI tests from SauceLabs to GH action simulators <a name="move-ui-tests-to-gh-actions"></a>

Date: February 20th 2024
Contributors: @brustolin, @philipphofmann, @kahest

As of February 20, 2024, we have severe problems with the UI tests on SauceLabs:

1. Running the UI tests on iOS 16 continuously fails with an internal server error.

```bash
08:43:42 ERR Failed to pass threshold suite=iOS-16
08:43:43 ERR Suite finished. passed=false suite=iOS-16 url=https://app.saucelabs.com/tests/92e4f31ed2e0464caa069ac36fed4a1a
08:43:50 WRN Failed to retrieve the console output. error="internal server error" suite=iOS-16
08:43:52 INF Suites in progress: 0
08:43:59 WRN unable to report result to insights error="internal server error" action=loading-xml-report
08:43:59 WRN unable to report result to insights error="internal server error" action=parsingXML jobID=92e4f31ed2e0464caa069ac36fed4a1a
```

2. The test runs for iOS 17 keep hanging forever and frequently time out.
3. Until February 19, 2024 we had a retry mechanism for running SauceLabs UI tests because they
   frequently failed to tun.

Working with such an unreliable tool in CI is a killer for developer productivity. When looking at
our UI test suite, we currently have one UI test that should run on an actual device: . This test
validates the data from our screen frames logic, and validating that it works correctly on an iPhone
Pro with 120 fps makes sense. Apart from that, running all the UI tests on different simulators in
CI should be enough to surface most of our bugs. Fighting against SauceLabs and not relying on it is
worse than running UI tests on simulators and accepting the fact that they might not capture 100% of
bugs and regressions.

Another major reason why we chose SauceLabs in the past was the support of running UI tests on older
iOS versions, which are not supported on GH action simulators. This was vital when we dealt with
severe bugs when swizzling UIViewControllers. We don’t face that challenge anymore because the
solution is stable, and we don’t receive any bugs anymore. The lowest supported simulator version on
GH actions is currently iOS 13. Given the low market share of iOS 12, it’s acceptable to not run our
UI tests on iOS 12 and lower even though we support them.

All that said, we should replace running UI tests in SauceLabs with running them on different iOS
versions with GH actions.

It’s worth noting that we want to keep running benchmark tests on SauceLabs as they run stable.

## 17. Removing SentryPrivate <a name="removing-sentryprivate"></a>

Date: March 4th 2024
Contributors: @brustolin, @philipphofmann, @kahest

With the necessity of using Swift, we introduced a secondary framework that was a Sentry dependency.
That means we could not write a public API in Swift or access the core classes from Swift code.
Another problem is that some users were experiencing issues when compiling the framework in CI.

Swift is the present and has a long future ahead of it for Apple development. It's less verbose,
requires fewer files, and is more powerful when it comes to language features.

Because of all of this, we decided that we want Swift for the core framework. The only obstacle
is that SPM doesn't support two languages for the same target. To solve this, we exposed
Sentry as a pre-built binary for SPM. This adds the benefit of Sentry not being
compiled with the project, which speeds up build time.

Another challenge we face with this decision is where to host the pre-compiled framework.
We choose to use git release assets. To understand CI changes needed to publish the framework
please refer to this [PR](https://github.com/getsentry/sentry-cocoa/pull/3623).

When coding with Swift be aware of two things:

1. If you want to use swift code in an Objc file: `#import "SentrySwift.h"`
2. If you want to use Objc code from Swift, first add the desired header file to `SentryInternal.h`, then, in your Swift file, `@_implementationOnly import _SentryPrivate` (the underscore makes auto-complete ignore it since we dont want users importing this module).

## 18. Enabling C++/Objective-c++ interoperability for visionOS

Date: October 23, 2024
Contributors: @brustolin, @philipphofmann

To enable visionOS support with the Sentry static framework, you need to set the `SWIFT_OBJC_INTEROP_MODE` build setting to `objcxx`. This setting will only be applied for visionOS, but because much of the codebase is shared across platforms, this change introduces a limitation: we won’t be able to call C functions directly from Swift code.

However, C functions can still be accessed from code that is conditionally compiled using directives, such as `#if os(iOS)`.

## 19. Deserializing Events

Date: January 16, 2025
Contributors: @brustolin, @philipphofmann, @armcknight, @philprime

Decision: Mutual Agreement on Option B

Comments:

1. @philprime: I would prefer to manually (because automatically is not possible without external tools) write extensions of existing Objective-C classes to conform to Decodable, then use the JSONDecoder. If the variables of the classes/structs do not match the JSON spec (i.e. ipAddress in Swift, but ip_address serialized), we might have to implement custom CodingKeys anyways.
2. @brustolin: I agree with @philprime , manually writing the Decodable extensions for ObjC classes seems to be the best approach right now.
3. @armcknight: I think the best bet to get the actual work done that is needed is to go with option B, vs all the refactors that would be needed to use Codable to go with A. Then, protocol APIs could be migrated from ObjC to Swift as-needed and converted to Codable.
4. @philipphofmann: I think Option B/ manually deserializing is the way to go for now. I actually tried it and it seemed a bit wrong. I evaluated the other options and with all your input, I agree with doing it manually. We do it once and then all good. Thanks everyone.

### Background

To report fatal app hangs and measure how long an app hangs lasts ([GH Epic](https://github.com/getsentry/sentry-cocoa/issues/4261)), we need to serialize events to disk, deserialize, modify, and send them to Sentry. As of January 14, 2025, the Cocoa SDK doesn’t support deserializing events. As the fatal app hangs must go through beforeSend, we can’t simply modify the serialized JSON stored on disk. Instead, we must deserialize the event JSON and initialize a SentryEvent so that it can go through beforeSend.

As of January 14, 2025, all the serialization is custom-made with the [SentrySerializable](https://github.com/getsentry/sentry-cocoa/blob/main/Sources/Sentry/Public/SentrySerializable.h) protocol:

```objectivec
@protocol SentrySerializable <NSObject>

- (NSDictionary<NSString *, id> *)serialize;

@end
```

The SDK manually creates a JSON-like dict:

```objectivec
- (NSDictionary<NSString *, id> *)serialize
{
    return @{ @"city" : self.city, @"country_code" : self.countryCode, @"region" : self.region };
}
```

And then the [SentryEnvelope](https://github.com/getsentry/sentry-cocoa/blob/72e34fae44b817d8c12490bbc5c1ce7540f86762/Sources/Sentry/SentryEnvelope.m#L70-L90) calls serialize on the event and then converts it to JSON data.

```objectivec
NSData *json = [SentrySerialization dataWithJSONObject:[event serialize]];
```

To implement a deserialized method, we would need to manually implement the counterparts, which is plenty of code. As ObjC is slowly dying out and the future is Swift, we would like to avoid writing plenty of ObjC code that we will convert to Swift in the future.

### Option A: Use Swifts Built In Codable and convert Serializable Classes to Swift

As Swift has a built-in [Decoding and Encoding](https://developer.apple.com/documentation/foundation/archives_and_serialization/encoding_and_decoding_custom_types) mechanisms it makes sense to explore this option.

Serializing a struct in Swift to JSON is not much code:

```objectivec
struct Language: Codable {
    var name: String
    var version: Int
}

let swift = Language(name: "Swift", version: 6)

let encoder = JSONEncoder()
if let encoded = try? encoder.encode(swift) {
    // save `encoded` somewhere
}
```

The advantage is that we don’t have to manually create the dictionaries in serialize and a potential deserialize method. The problem is that this only works with Swift structs and classes. We can’t use Swift structs, as they’re not working in ObjC. So, we need to convert the classes to serialize and deserialize to Swift.

The major challenge is that doing this without breaking changes for both Swift and ObjC is extremely hard to achieve. One major problem is that some existing classes such as SentryUser overwrite the `- (NSUInteger)hash` method, which is `var hash: [Int](https://developer.apple.com/documentation/swift/int) { get }` in Swift. When converting SentryUser to Swift, calling `user.hash()` converts to `user.hash`. While most of our users don’t call this method, it still is a breaking change. And that’s only one issue we found when converting classes to Swift.

To do this conversion safely, we should do it in a major release. We need to convert all public protocol classes to Swift. Maybe it even makes sense to convert all public classes to Swift to avoid issues with our package managers that get confused when there is a mix of public classes of Swift and ObjC. SPM, for example, doesn’t allow this, and we need to precompile our SDK to be compatible.

The [SentryEnvelope](https://github.com/getsentry/sentry-cocoa/blob/72e34fae44b817d8c12490bbc5c1ce7540f86762/Sources/Sentry/SentryEnvelope.m#L70-L90) first creates a JSON dict and then converts it to JSON data. Instead, we could directly use the Swift JSONEncoder to save one step in between. This would convert the classes to JSON data directly.

```objectivec
NSData *json = [SentrySerialization dataWithJSONObject:[event serialize]];
```

All that said, I suggest converting all public protocol classes to Swift and switching to Swift Codable for serialization, cause it will be less code and more future-proof. Of course, we will run into problems and challenges on the way, but it’s worth doing it.

#### Pros

1. Less code.
2. More Swift code is more future-proof.

#### Cons

- Major release
- Risk of adding bugs

### Option B: Add Deserialize in Swift

We could implement all deserializing code in Swift without requiring a major version. The implementation would be the counterpart of ObjC serialize implementations, but written in Swift.

#### Pros

1. No major
2. Low risk of introducing bugs
3. Full control of serializing and deserializing

#### Cons

1. Potentially slightly higher maintenance effort, which is negligible as we hardly change the protocol classes.

_Sample for implementation of Codable:_

```swift
@_implementationOnly import _SentryPrivate
import Foundation

// User is the Swift name of SentryUser
extension User: Codable {
    private enum CodingKeys: String, CodingKey {
        case id
        case email
        case username
        case ipAddress
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(userId, forKey: .id)
        try container.encode(email, forKey: .email)
        try container.encode(username, forKey: .username)
        try container.encode(ipAddress, forKey: .ipAddress)
    }

    public required convenience init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(userId: try container.decode(String.self, forKey: .id))
        email = try container.decode(String.self, forKey: .email)
        username = try container.decode(String.self, forKey: .username)
        ipAddress = try container.decode(String.self, forKey: .ipAddress)
    }
}
```

### Option C: Duplicate protocol classes and use Swift Codable

We do option A, but we keep the public ObjC classes, duplicate them in Swift, and use the internal Swift classes only for serializing and deserializing. Once we have a major release, we replace the ObjC classes with the internal Swift classes.

We can also start with this option to evaluate Swift Codable and switch to option A once we’re confident it’s working correctly.

#### Pros

1. No major.
2. We can refactor it step by step.
3. The risk of introducing bugs can be distributed across multiple releases.

#### Cons

1. Duplicate code.

## 20. Platform version support

Date: March 11, 2025
Contributors: @armcknight, @philipphofmann, @kahest

We will support versions of each platform going back 4 major versions, but we support no version which is not debuggable by the current Xcode required to submit apps to stores. There are 3 considerations:

1. The distribution of events we receive from the various versions of iOS etc in the wild.
2. Xcode support. As of the time of this writing, the oldest version of Xcode that can still submit apps to the app store is Xcode 15, which supports back to iOS 12, while the current is iOS 18.
3. GitHub Actions support. This dictates which versions we can automatically test. Their oldest [macOS runner image](https://github.com/actions/runner-images/tree/main/images/macos) is `macos-13` with support going back to iOS 16.1

Our major-4 standard would place us right in the middle of the earliest Xcode and GitHub Actions supported versions, which seems like a reasonable standard.

Those versions that cannot be automatically tested with GitHub Actions shall be declared as "best effort" support.

See previous discussion at https://github.com/getsentry/sentry-cocoa/issues/3846.

## 21. Use preinstalled GH actions simulators

Date: April 2nd, 2025
Contributors: @philipphofmann, @philprime

Creating simulators in GH actions can take up to five minutes or more. Instead, we use the preinstalled simulators for unit and UI tests to speed up CI. We also noticed that tests are more likely to flake due to being unable to launch the app for UI tests and such. We don't have hard evidence to prove this, and these problems could vanish if GH action runners improve. It makes sense to work with what's preinstalled instead and not messing around with the CI environment. If we need to test on a specific OS version, we should use a GH action image with an Xcode version tied to that specific OS version.

## 22. Do not use Swift String constants in ObjC code

Date: April 11, 2025
Contributors: @philipphofmann, @philprime, @kahest

Due to a potential memory-management bug in the Swift standard library for bridging `String` to Objective-C, we experienced SDK crashes when accessing Swift String constants from an Objective-C `NSBlock` closure.

To avoid this issue, we should not use Swift String constants in Objective-C code and instead define them as Objective-C constants.

Related links:

- https://github.com/getsentry/sentry-cocoa/issues/4887
- https://github.com/getsentry/sentry-cocoa/pull/4910

## 23. Decodable conformances to ObjC types

Date: June 24th, 2025
Contributors: @noahsmartin, @philipphofmann

A few types that are defined in ObjC have Decodable conformances in "Sources/Swift/Protocol/Codable/". This works for xcodebuild where ObjC and Swift are in the same target
but not for SPM where ObjC and Swift have to be in different targets. This is because Swift does not support adding a protocol conformance to a type in a different module
than the one the type/protocol is defined in. To work around this Swift code subclasses the ObjC type and adds the conformance to the subclass. It is then decoded as a
subclass and cast back to the superclass. This is only done for SPM, not xcodebuild, because the Codable conformance is part of the public API and therefore requires a
major version bump to change.

Future types conforming to Decodable can be written in Swift from the start and therefore have the conformance added directly to the type.

## 24. v9

Date: July 9th, 2025
Contributors: @noahsmartin, @philipphofmann

Work on the v9 SDK is being done behind the compiler flag `SDK_V9`. CI builds the SDK with this flag enabled to ensure it does not break during the course of non-v9 development. This SDK version will focus on quality and be a part of Sentry’s quality quarter initiative. Notably, the minimum supported OS version will be bumped in this release. The changelog for this release is being tracked in [CHANGELOG-v9.md](../CHANGELOG-v9.md).

## 25. v8 Branch

Date: Oct 2nd, 2025
Contributors: @philipphofmann, @philprime, @kahest, @noahsmartin, @itaybre

As of Oct 1st 2025, the [main branch](https://github.com/getsentry/sentry-cocoa/tree/main) is for v9 and the branch [v8.x](https://github.com/getsentry/sentry-cocoa/tree/v8.x) is for v8.

To continue supporting users on version 8, we have created a dedicated v8 branch. This is the first time in the SDK’s history that we’ve maintained a legacy branch. Since v8 was released over two years ago, and with new features like Session Replay shipped this year, we know some important customers still require bugfixes on v8 before moving to v9. Maintaining a separate branch allows us to deliver those fixes without complicating the v9 release process.

## 26. Remove iOS 16 support

Date: October 28, 2025
Contributors: @philprime, @philipphofmann, @itaybre

While we keep supporting iOS 16 in the v9 SDK, we will remove testing in iOS 16 due to flakiness when running on GitHub Actions simulators as the test runners keep timing out.

## 27. No local symbolication of crashes

Date: Nov 7th, 2025
Contributors: @noahsmartin, @philipphofmann

We decided to remove local symbolication. The existing local symbolication was not signal-safe and caused deadlocks (https://github.com/getsentry/sentry-cocoa/issues/6560).
It is possible to implement local symbolication that does not cause deadlocks; however, it would be a debug-only feature, since in production apps should have their symbols stripped and only available in the dSYM. Therefore, to quickly fix the issue, we decided to remove all unsafe local symbolication in v9. The addition of signal-safe symbolication for binaries with symbols can always be added in a future minor version.

## 28. swift-log dependency removal

Date: 10.11.2025
Contributors: @philipphofmann, @noahsmartin, @denrase

The `swift-log` dependeceny we have added is primarly intendet to be used on backaned projects. While it could be used on the client, we do not want to have external dependencies in our `Package.swift`. So fot it and other logging integrations, a separate repo will be created.

## 29. Change macOS deployment target to 10.14

Date: November 19, 2025
Contributors: @philprime, @philipphofmann, @itaybre, @noahsmartin

Our internal data has shown that ~0.25% of events originate from macOS 10.14 and earlier.
While this number is very low, there is not apparent reason to not support it, therefore we will change the macOS deployment target to 10.14 to allow users to use the SDK on macOS 10.14 and later.

The main reason for choosing exactly this version as the earliest supported version is that it's the first one offering `NWPathMonitor` as a replacement for `SCNetworkReachability`.

Related links:

- https://github.com/getsentry/sentry-cocoa/issues/6758
- https://github.com/getsentry/sentry-cocoa/pull/6873

## 30. Deprecate Carthage Support

Date: November 28, 2025
Contributors: @philprime, @philipphofmann, @itaybre

We have found that Carthage does not support downloading multiple XCFrameworks from GitHub Releases, nor does there appear to be an easy workaround for this limitation. This wasn't a recent change, but by design (see the related PR), so Carthage was broken for some time without any user complaints, giving us confidence that very few people use Carthage for integrating with Sentry.
We also decided to streamline our integrations by reducing the number of package managers that build from source. Therefore, we have decided to deprecate all official Carthage support with v9. Users may still be able to use Carthage, but it will no longer be recommended or officially supported.

Related:

- Fix for multiple files in Releases (stale for months): https://github.com/Carthage/Carthage/pull/3398

## 31. 3rd Party Library Integrations

Date: December 4th, 2025
Contributors: @itaybre, @philipphofmann

### Background

SPM downloads all declared dependencies in a package, even if none of the actually added modules use them. If `sentry-cocoa` declares dependencies like **CocoaLumberjack** or **SwiftLog**, all downstream consumers download these libraries, even if they don't use the corresponding integrations.

### Agreed solution

**Keep all code in `sentry-cocoa`, but mirror releases into individual repositories**

SPM users import the integration repos, but implementation lives in `sentry-cocoa`. Automated workflows push integration-specific code into dedicated repos during release.

The idea comes from this repo: https://github.com/marvinpinto/action-automatic-releases

#### Pros

- Source of truth stays in **one repository**.
- Development flow simpler (single CI, single contribution workflow).
- Users still get the benefit of **modular SPM dependencies**, without downloading everything.
- Mirrors how some SDKs manage platform-specific or optional components

#### Cons

- Requires building a **custom mirroring release workflow**.
- Potential risk of divergence if mirror fails or is misconfigured.
- Release cadence may still be tied to `sentry-cocoa` unless new workflows are built.
- Requires tooling to ensure code in the main repo remains cleanly partitioned.

### Discarded options

<details>
  <summary>See options</summary>

#### Option 1: Move all integrations into new repository/ies

Two possible sub-variants:

- Option A — One repository containing _all_ integrations
- Option B — Group integrations by theme (e.g., logging integrations, feature-flag integrations)

Pros:

- Integrations _can_ (doesn't mean they should) have **independent release schedules** from `sentry-cocoa`.
- The main `sentry-cocoa` package remains **lean** and dependency-free.
- Users only download dependencies for the specific integrations they choose.
- The code remains centralized enough that cross-integration changes are simpler

Cons:

- Increases team workload due to more repositories to monitor.
- Requires many new repository setup.
- Cross-repo changes become harder.
- Risk of fragmentation: documentation, ownership, issue tracking become more distributed.
- Changes may require PRs across multiple repos.

#### Option 2: One integration per repository

Pros:

- Users import only the exact integration they need.
- Extremely granular release management.
- Clean separation of concerns and dependency trees.

Cons:

- This is the **maximum possible repo overhead**.
- Cross-integration changes require coordinating multiple PRs.
- Significant overhead in monitoring issues and security alerts.
- Harder to keep documentation centralized or coherent.

#### Option 3: Make Package.swift dynamic

This is a wild idea, but we have to double check if using `canImport(SwiftLog)` works for enabling the SwiftLog dependency.

Needs a POC to confirm this is possible

</details>

## 32. Remove HybridSDK target

Date: December 10, 2025
Contributors: @itaybre, @philprime, @philipphofmann

Until v9.1.0, we maintained a separate variant of the SDK with additional public headers and APIs intended for downstream SDKs (React Native, Flutter, .NET, and our SwiftUI variant). This meant any change that affected our distribution system required maintaining at least one extra variant of the SDK, which increased the team's workload significantly:

- Extra linting jobs
- Additional integration tests
- More complex header management (Public, HybridPublic, modulemap)
- Additional SDK variants if we want to migrate CocoaPods to XCFrameworks

However, there is nothing stopping users from using these APIs. They could simply change their dependency to the HybridSDK variant and access any of the "internal" APIs, so the separation provided no real protection.

Given these drawbacks with no tangible benefits, we decided to remove the HybridSDK submodule and subspec, merging all APIs into the regular target. Moving forward, we will treat Hybrid SDKs as first-class citizens by:

- Exposing required APIs in a documented manner
- Avoiding breaking changes to these APIs in minor versions
- Using naming conventions or namespaces (TBD) to clearly distinguish internal APIs from user-facing ones, discouraging direct usage by end users

Steps:

1. Consolidate Headers into the main target and remove `HybridSDK` subspec
2. Update downstream SDKs
3. Align on an API naming convention (ask other maintainers for input regarding what they need)

## 33. `SentryCrashBinaryImageCache` initializes off the main thread

Date: April 21st 2026
Contributors: @noahsmartin, @itaybre, @philprime, @supervacuus

We decided that `SentryCrashBinaryImageCache` (`BIC`) must not be initialized on the main thread, because `dyld_register_image_load_callback()` holds the `dyld` reader lock for the entirety of the replay over already-loaded images, and the per-image callback work is too expensive to run on main during `SentrySDK.start`.
We also decided that the debug-image names used in VC swizzling will be decoupled from `BIC` initialization and will load their own snapshot via `_dyld_image_count()`/`_dyld_get_image_name()` on the main thread.
We accept the trade-offs this introduces:

VC swizzling's name iteration on the main thread acquires the `dyld` reader lock for each name. This contends with the `BIC`'s background replay, which holds the same lock for its full duration.
The VC swizzling iteration is racy by design: index bounds can change during iteration. Using `compactMap` makes this safe with respect to stale indices (no null pointer dereferences when `_dyld_get_image_name()` returns `nil` for an out-of-bounds index), at the cost of potentially missing images loaded concurrently.
VC swizzling provides a stale list of debug image names for any framework loaded or unloaded after the list is initialized, because the snapshot is taken once and not updated.

These trade-offs are acceptable because the VC swizzling path is optional (users can disable it) and its incomplete or stale debug image data is less correctness-relevant than `BIC`'s, which is core SDK infrastructure consumed by the crash reporter.
Related links:

- https://github.com/getsentry/sentry-cocoa/pull/7269
- https://github.com/getsentry/sentry-cocoa/pull/7821
- https://github.com/getsentry/sentry-cocoa/pull/7823

## 34. Session Replay Network Details: Body Capture Strategy

Date: April 27, 2026
Contributors: @43jay, @philprime, @itaybre

We chose method swizzling over `NSURLProtocol` for capturing HTTP request/response bodies in Session Replay. Three alternative approaches were evaluated and discarded.

### Why not `NSURLProtocol`

`NSURLProtocol` was the most commonly suggested alternative (used by tools we evaluated), but has three critical problems in an SDK context:

1. Any URLSessionConfiguration that overwrites `protocolClasses` **silently drops** Sentry's protocol without warning. This is common in apps with custom networking stacks.
2. The protocol's internal session handles TLS, **bypassing the app's certificate pinning** delegate. An SDK must never break the host app's security model.
3. Risk of silently dropping delegate callbacks that the app depends on, e.g. custom ones added by the SDK user or by other libraries.

### Why not stream wrapping

Wrapping [`URLRequest.httpBodyStream`](https://developer.apple.com/documentation/foundation/urlrequest/httpbodystream) with a tee-ing `InputStream` subclass was discarded because `InputStream` subclassing is fragile on iOS and would require injecting the wrapper early enough via `protocolClasses` swizzling, reintroducing the same risks as `NSURLProtocol`.

### What we capture

**Request bodies**: Read `originalRequest.HTTPBody` (a concrete `Data` object) when the swizzled `setState:` fires. We never read `httpBodyStream` because it is read-once and consuming it would break the request. This covers the majority of use cases; stream-based bodies (large file uploads) are intentionally unsupported.

**Response bodies**: Swizzle `dataTaskWithRequest:completionHandler:` and `dataTaskWithURL:completionHandler:` on `NSURLSession` to wrap the completion handler and capture the response `NSData` before delegating to the original handler.

### Scoping: completion-handler dataTasks only

Delegate-based data tasks were excluded from the initial implementation because:

1. Response data arrives in chunks via `URLSession:dataTask:didReceiveData:` rather than all at once.
2. Multiple tasks can share the same delegate instance, complicating per-task accumulation.
3. The delegate is owned by the app, not by Sentry — swizzling it is riskier.

Upload and download tasks were excluded pending user demand. Download tasks are typically large binary GETs where body capture adds little value.

### Size limit and content filtering

Body data is truncated to 150KB, matching the `NETWORK_BODY_MAX_SIZE` constant in sentry-javascript's replay-internal.
Only JSON, text, and form-urlencoded bodies are parsed; binary content types produce a placeholder string.
Truncation adds a warning (`MAYBE_JSON_TRUNCATED` or `TEXT_TRUNCATED`) so the Sentry UI can indicate incomplete data.

### Gating

The feature requires explicit opt-in via `SentryReplayOptions.networkDetailAllowUrls` (URL allowlist).
Body capture within that gate is controlled by `networkCaptureBodies` (default `true`).
The swizzling for response capture is skipped entirely when `networkDetailAllowUrls` is empty, so there is zero overhead for users who don't opt in.

Related links:

- https://github.com/getsentry/sentry-cocoa/issues/4944
- https://github.com/getsentry/sentry/issues/84596 (cross-platform parent)
- PRs #7580, #7581, #7582, #7584, #7585, #7588, #7590
- Android implementation: https://github.com/getsentry/sentry-java/pull/4919

## 35. KSCrash Migration Strategy: Dual Integrations on `main`

Date: June 30th, 2026
Contributors: @NinjaLikesCheez, @philprime, @philipphofmann, @itaybre, @supervacuus

> **Partially superseded by [decision 40](#40-develop-v10-on-main-then-branch-off-v9):** Backend selection is temporary until V9 branches off for maintenance. V10 continues on `main` with KSCrash alone; backend-version traits and legacy recorder sources are removed before its first release.

We are migrating from `SentryCrash` (a KSCrash v1.x fork with renamed identifiers) to KSCrash 2.x, with the new integration (`SentryKSCrashIntegration`) becoming the default crash handler in v10. `SentryCrash` will be removed entirely when the migration is complete.

We chose to ship both `SentryCrashIntegration` and `SentryKSCrashIntegration` on `main` simultaneously (Option B), rather than keeping KSCrash work on a long-lived feature branch (Option A).

### Option A: Long-lived feature branch (rejected)

Keep all KSCrash work on a dedicated branch and merge back to `main` in one big-bang PR when complete.

Pros:

- No impact on `main` until work is done
- Freedom to iterate without gating concerns

Cons:

- Long-lived branches diverge; merge conflicts galore
- The final merge PR is large, hard to review, and risky to ship
- Other teams (React Native, Flutter, Unity) have to swap branches to test
- E2E testing requires bi-directional syncing between the integration branch and `main`

### Option B: Dual integrations on `main` (chosen)

The integrations initially used a separate migration switch. At the V10 cutover, `SDK_V10` became the single switch: V10 builds compile and activate `SentryKSCrashIntegration`, while V9 builds continue to use `SentryCrashIntegration`. The Xcode `SentryV10` scheme builds the internal KSCrash-backed SDK and SwiftUI targets; V10 ObjC-wrapper builds use the source package instead of the V9-only Xcode dependency graph. For SwiftPM, setting the `SDK_V10` environment variable selects the source-built product and enables the V10 compiler settings and KSCrash target dependency. In trait-capable manifests, the `V10` trait enables the same compiler settings and target dependency.

Pros:

- Work ships incrementally to `main`; no merge conflict mess
- V10 exercises the crash reporter that it will ship by default
- V9 does not compile or link the new KSCrash integration
- Easier code review — changes land in small, reviewable chunks

### V10 recorder compile-out contract

- Ownership boundary: `Sources/SentryCrash/**` is the legacy implementation; SDK-owned code outside that tree remains SDK-owned regardless of historical names.
- Preserve each SDK use case before excluding its current implementation; use the [migration ledger](https://github.com/getsentry/sentry-cocoa/blob/fec546cd2068ee68b0c67d62fd6a86fb45cdb1f6/develop-docs/SENTRYCRASH_V10_MIGRATION_LEDGER.md) (removed after [#9611](https://github.com/getsentry/sentry-cocoa/pull/9611)) as the source-level responsibility inventory.
- `SDK_V10` selects permanent V9/V10 backend implementations.
- `SENTRY_DISABLE_SENTRYCRASH_V10` marks only unresolved V10 migration behavior.
  - Every production marker has an explicit V10 path, `KSCRASH_TODO`, durable issue, ledger acceptance ID, and positive removal test.
  - Reduced test assertions use the same issue and acceptance ID.
  - Remove the marker after every temporary route is replaced or explicitly rejected.
- SwiftPM selection:
  - `SDK_V10=1` and the base-manifest route exclude legacy files.
  - The `V10` trait compiles guarded legacy files as empty translation units because traits cannot change source exclusions.
  - All routes build the full `SentryObjCInternal` target and enforce the same object contract.
- Compatibility allowlist:
  - `__sentry_cxa_throw` and `__sentry_cxa_rethrow` preserve the Unity/native ABI handoff.
  - `SentryCrashExceptionApplication` remains public and must forward to the active backend.
- Packaged headers must not declare excluded implementations or import a legacy implementation header.
- Binary-image provider boundary:
  - `SentryBinaryImageCache` remains the sole retained SDK cache and owns the provider lifecycle; its internal provider protocol uses only Sentry image models and primitive types (i.e., doesn't expose any types from KSCrash).
  - V9 adapts the legacy callbacks. V10 uses a stateless pull adapter over KSCrash RecordingCore: initialize with idempotent `ksdl_init()`, read `ksbic_getImages()`, and add dyld explicitly with `ksbic_getDyldHeader()` and `ksbic_getDyldPath()`.
  - The V10 adapter must not register KSCrash's image-added callback, because the C++ V2 throw swapper uses that slot for newly loaded images and there is no generic multi-subscribe API. Cache refresh before enumeration and after lookup misses discovers dynamic images without displacing that callback.
  - SwiftPM manifests depend directly on `RecordingCore`. The Xcode `SentryV10` target keeps only its existing `Recording` product dependency and imports `KSCrashRecordingCore` transitively; adding both overlapping products causes Xcode package artifact collisions.
- Memory and initial-context boundaries:
  - `SentryExtraContextProvider` reads `SentryMemoryMetricsProvider` directly. The default provider preserves the existing host free-memory and current-task internal-plus-compressed-memory semantics in both V9 and V10.
  - `SentryHub` invokes `SentryScopeContextEnricher` directly. The default SDK-owned enricher and system-info provider populate OS, device, app, and runtime contexts without importing or initializing SentryCrash.
  - The system-info provider uses the binary-image cache for the main executable UUID and loaded-image jailbreak check, and preserves the existing build type, memory, model, architecture, and timestamp mappings.
  - V10 intentionally omits the device/app hash (`device_app_hash`), which V9 derives from the vendor identifier or MAC address. KSCrash still computes its own hash and stores it on the device, but the SDK doesn't send it.
  - V10 intentionally omits the legacy `device.locale`; `culture.locale` remains its replacement. All other supported initial-context fields use shared V9/V10 policy.
  - `SentryCrashReporter` and `SentryDefaultCrashReporter` are V9-only and do not expose memory, system-info, or scope-enrichment capabilities.
- Active crash-state and reporter boundaries:
  - Shared SDK consumers depend only on `SentryCrashReporterState`; V10 satisfies it with `SentryKSCrash.Query`.
  - `SentryHub` receives active crash state directly. Watchdog logic receives active crash state and the SDK-owned `targetEnvironment(simulator)` value directly.
  - The broad `SentryCrashReporter` protocol, its dependency-container factory, and `SentryDefaultCrashReporter` remain V9-only for legacy duration and introspection clients.
  - V10 has no broad reporter facade or zero-value placeholder. The reporter-facade removal tracked by [#8800](https://github.com/getsentry/sentry-cocoa/issues/8800) deleted `SentryKSCrash.UnavailableReporter` and its `SENTRY_DISABLE_SENTRYCRASH_V10` factory marker.
- Current-thread stack-capture boundary:
  - V9 uses `SentryCrashStackCursor_SelfThread`; V10 uses `SentryKSCrash.CurrentThreadStackProvider` over KSCrash RecordingCore.
  - SDK-side current-thread capture remains available when crash handling is disabled, and `swiftAsyncStacktraces` configures the active backend for both fatal and nonfatal captures.
  - `SentryCrashStackCursor_Backtrace.c` and `SentryCrashStackCursor_SelfThread.m` are V9-only; all-thread V10 capture still temporarily retains the machine-context cursor path.
- Exact retained Tool implementations and SDK clients:
  - `SentryCrashCPU.c`, `SentryCrashCPU_arm.c`, `SentryCrashCPU_arm64.c`, `SentryCrashCPU_x86_32.c`, `SentryCrashCPU_x86_64.c`: thread inspection and stack capture.
  - `SentryCrashMachineContext.c`: thread inspector, stacktrace builder, and machine-context wrapper.
  - `SentryCrashMemory.c`: profiler backtrace validation and stack cursors.
  - `SentryCrashStackCursor.c`, `SentryCrashStackCursor_MachineContext.c`: all-thread stack capture.
  - `SentryCrashThread.c`: thread inspection, stack building, and span thread metadata.
- View-hierarchy serialization boundary:
  - `SentryViewHierarchyProviderHelper` uses an SDK-owned streaming JSON writer for both memory and file output. It preserves field order, escaping, floating-point formatting, depth truncation, and immediate output-error propagation without first building a Foundation object graph.
  - File output uses the SDK-owned exact-write helper introduced for session replay. `SentryCrashJSONCodec.c` and `SentryCrashFileUtils.c` remain available to V9's recorder but are excluded from every V10 route.
  - V9 invokes view-hierarchy attachment capture from SentryCrash's on-crash callback, in the context of whichever crash handler is processing the crash. The UIKit/Objective-C traversal is not async-signal-safe, and the C writer does not make the overall operation safe, but this execution context is a real reason to retain bounded streaming and avoid a second object graph.
  - V10 does not reproduce that unsafe callback arrangement. Restoring fatal view-hierarchy attachments under [#8273](https://github.com/getsentry/sentry-cocoa/issues/8273) and [#8532](https://github.com/getsentry/sentry-cocoa/issues/8532) requires a proven post-report-writing or otherwise safe hook; do not invoke Swift, Objective-C, or UIKit from a signal handler merely to preserve V9's timing.
  - The small C writer is currently a migration-scope, byte-parity, and constrained-execution-context choice, not a permanent conclusion that serialization architecturally requires C.
  - Treat the writer, UIKit traversal, memory/file output adapters, and fatal-attachment hook as one Swift-modernization assessment cluster. A future Swift implementation is preferred when its execution context is proven safe and it retains streaming output, deterministic legacy-compatible bytes, immediate write-error propagation, bounded nesting, shared V9/V10 behavior, and does not build a second Foundation object graph or add main-thread work. The focused writer and provider fixtures define that replacement contract.
- Process-time boundary:
  - SDK-owned `SentrySysctlObjC` queries Darwin directly for system boot time and the current process start time, preserving microsecond precision and the epoch fallback on errors.
  - KSCrash reads the same `kern.boottime` kernel value, so using its sysctl wrapper would not materially align boot-time semantics. Its `app_start_time` and `process_start_*` report fields describe System-monitor initialization, not the kernel process start used by Sentry app-start tracking.
  - Keep these SDK timestamps backend-neutral for V10. Consolidating the duplicate Darwin queries behind a future upstream capability is optional follow-up work, not a V10 release blocker.
  - `SentryCrashSysCtl.c` remains available to V9's legacy system monitor and is excluded from every V10 route.
- Definition of done:
  - No V10 source/object from `Sources/SentryCrash/**`, retained Tool, temporary reporter, or migration marker remains.
  - Xcode, SwiftPM environment/trait/base-manifest, and dynamic/static products have the same KSCrash backend contract.
  - Exact object, symbol, class, compatibility, scope-sync, and header audits pass.

## 36. Breadcrumb persistence durability and caller latency

Date: August 5, 2026
Contributors: @philprime, @itaybre, @NinjaLikesCheez, @philipphofmann

Reports of watchdog breadcrumb file writes causing app hangs showed that average filesystem write performance does not account for tail latency. We serialize and persist breadcrumbs on a serial utility queue so a blocked filesystem operation cannot block the thread adding a breadcrumb; see https://github.com/getsentry/sentry-cocoa/issues/7794.

This preserves the order of completed persistence operations but can lose any breadcrumbs still queued when the OS abruptly terminates the process. Watchdog and OOM terminations do not provide a final callback in which the SDK can safely perform a synchronous flush, so a crash-time synchronous fallback cannot restore this durability guarantee. This aligns with the [crash-safe telemetry buffer guidance for abnormal process termination](https://develop.sentry.dev/sdk/foundations/processing/telemetry-processor/mobile-telemetry-processor/#abnormal-process-termination). We accept this trade-off to prevent breadcrumb persistence from causing an app hang.

## 37. Strip DWARF from prebuilt SentryObjC static binaries

Date: September 8, 2026
Contributors: @philprime, @itaybre, @NinjaLikesCheez, @supervacuus

`SentryObjC-Static.xcframework` contained debug-map entries that referenced object files in the CI build directory, but those object files were not included in the distributed artifact. Consumers therefore received warnings when generating their application's dSYM, and the references could not provide usable debug information. These DWARF references are distinct from the Mach-O symbol table required for linking.

We decided to remove all DWARF debug information from the prebuilt static SentryObjC binary instead of embedding portable DWARF in every archived object file. A static library cannot ship a final reusable dSYM because addresses are assigned when the consumer links their application. Embedding portable DWARF would allow the consumer's linker to include SentryObjC debug information in the application's dSYM, but measurements showed a disproportionate distribution cost:

| Artifact                |  Stripped | Full DWARF |          Increase |
| ----------------------- | --------: | ---------: | ----------------: |
| Raw logical XCFramework | 158.99 MB |  521.79 MB | 362.80 MB, 228.2% |
| Compressed ZIP          |  37.99 MB |  138.08 MB | 100.09 MB, 263.4% |

The compressed release artifact would be 3.63 times larger. SwiftPM downloads declared remote binary targets during package resolution, so this cost would affect every consumer rather than only users who need SentryObjC debug information. The existing prebuilt static Sentry framework already disables debug information due to the same class of non-redistributable module-debugging references.

We accept that SentryObjC frames from this prebuilt static artifact cannot receive source-level DWARF symbolication, including file and line information or inline call frames. Linker symbols remain available when they survive the consumer's final link, allowing Symbolicator's Mach-O symbol-table fallback to provide function-name + offset symbolication. Dynamic frameworks continue to ship separate dSYMs. Consumers and downstream SDKs that require complete debug information should prefer building from source. If sufficient demand arises, we can reconsider publishing a separate debug-enabled binary artifact or repository without increasing downloads for all other users.

Related links:

- https://github.com/getsentry/sentry-cocoa/issues/8966
- https://github.com/getsentry/sentry-cocoa/pull/8979
- https://github.com/getsentry/sentry-cocoa/pull/8987
- https://github.com/getsentry/sentry-cocoa/pull/3800

## 38. Keep opt-out flags free of deprecation warnings

Date: September 22, 2026
Contributors: @philprime, @NinjaLikesCheez, @christophaigner

We decided to remove the compiler deprecation annotations from `enableAppHangTracking` in the [Swift options](../Sources/Swift/Options.swift) and its Objective-C wrappers while keeping the documentation about App Hang tracking's deprecation and removal in v10.

Deprecation warnings normally encourage users to stop using an API. App Hang tracking is enabled by default, however, so users must continue setting `enableAppHangTracking` to `false` to opt out until the next major release removes the feature. Removing that assignment would re-enable tracking. Enabling MetricKit does not replace the opt-out, so a compiler warning or automatic rename to `enableMetricKit` is not actionable migration guidance.

Keep opt-out flags usable without compiler deprecation warnings while they remain necessary to disable a deprecated feature. Document the planned removal and recommended alternative instead. This change preserves the existing default and runtime behavior.

Related links:

- https://github.com/getsentry/sentry-cocoa/issues/9093

## 39. Native SwiftPM test plans

Date: September 22, 2026
Contributors: @denrase, @NinjaLikesCheez

The profiler migration needs method-level exclusions matching the Xcode project's Base plan. SwiftPM manifest exclusions operate on files, while command-line skips duplicate test selection in CI and local instructions. We use a checked-in `SentrySPM` scheme and native V9/V10 Base plans to keep selection in Xcode's supported test configuration instead.

The plans include whole package test targets with static skips, enable coverage, pin English/US, and disable target parallelization. Invocations also disable parallel testing and pair `SDK_V10` with the matching plan. Profiler targets are included only in the V9 plan. Source-only preparation and opt-in compiler settings remain necessary; package schemes do not inherit the project's SDK configuration.

Existing project Base, Flaky, and TestServer coverage remains unchanged. Until those suites move, shared Base skip-policy changes must be reflected in both project and package plans. We accept that small configuration duplication rather than introducing synchronization tooling. Further package test migrations should extend these plans rather than add CI selection logic.

Related links:

- [Package test commands](TEST.md#package-tests-with-xcodebuild)
- [Shared package scheme](../.swiftpm/xcode/xcshareddata/xcschemes/SentrySPM.xcscheme)
- [Profiler migration](https://github.com/getsentry/sentry-cocoa/pull/9086)

## 40. Develop V10 on main, then branch off V9

Date: October 5, 2026
Contributors: Phil Niedertscheider, Itay Brenner, Mischan Toosarani-Hausberger

We continue to develop V10 on `main` alongside V9, then create a V9 maintenance branch before releasing V10. V9 will keep SentryCrash; `main` will use KSCrash only. This changes parts of [decision 35](#35-kscrash-migration-strategy-dual-integrations-on-main): choosing between V9 and V10 is only for development, and V10 may compile files whose SentryCrash code is disabled.

Until the branches split, V9 stays the default. Existing SwiftPM dependencies must keep working, whether they use defaults, only `NoUIFramework`, or disable default traits. Customers must not need a V9 trait or a different product/package to keep using V9.

This development work must support the current and previous Xcode majors (27 and 26). Existing V9 builds on older Xcode versions, including Xcode 16, must keep working too. With the Swift 6.1 manifest, developers select V10 using `SDK_V10=1`. The Swift 6.2+ manifest also supports the `V10` trait. We won't add workarounds just to support that trait on older Xcode versions, where it exposed V10 configuration headers to V9 builds.

Compiling a disabled SentryCrash file is acceptable; including its crash-recording code in a V10 binary or starting SentryCrash is not. Keep recorder code separate from shared SDK code. A `SentryCrash` name alone is not a reason to delete shared code or an API. Check the object files, final binaries, packaged headers and runtime behavior.

Before the first V10 release:

- Create the V9 maintenance branch.
- Remove SentryCrash and the V9 adapters, headers, targets, startup code and tests from `main`.
- Remove the V9/V10 selection flags and traits.
- Simplify manifests, Xcode settings, test apps and CI for KSCrash only.
- Delete tests and scripts needed only to select V9/V10 or check disabled SentryCrash files.
- Keep API, behavior, NoUI, resource and packaging checks that still apply.

Test both branches separately and verify that V10 no longer includes SentryCrash sources or dependencies.

Related links:

- [V10 backend isolation PR](https://github.com/getsentry/sentry-cocoa/pull/9182)
- [Remove SentryCrash from V10](https://github.com/getsentry/sentry-cocoa/issues/8319)
- [Files to remove or replace for V10](https://github.com/getsentry/sentry-cocoa/blob/fec546cd2068ee68b0c67d62fd6a86fb45cdb1f6/develop-docs/SENTRYCRASH_V10_MIGRATION_LEDGER.md) (removed after [#9611](https://github.com/getsentry/sentry-cocoa/pull/9611))
- [V10 build checks](BUILD.md#temporary-v10-development-verification)

## 41. Select SwiftPM V10 through the environment only

Date: October 30, 2026
Contributors: @denrase

Superseding the SwiftPM selection in decisions [35](#35-kscrash-migration-strategy-dual-integrations-on-main) and [40](#40-develop-v10-on-main-then-branch-off-v9), use `SDK_V10=1` as the only V10 selector. Remove the development-only `V10` trait rather than keep a no-op compatibility marker, so compiler settings, dependencies, and products cannot diverge. V9 defaults and unrelated traits remain unchanged. Remove the environment selector at the V9 branch split.

Related links:

- [V10 selection PR](https://github.com/getsentry/sentry-cocoa/pull/9458)
- [SwiftPM package](BUILD.md#swiftpm-package)

## 42. Crash handler and MetricKit as parallel event sources

Date: October 29, 2026
Contributors: @itaybre, @philprime

A run can end in a way the SDK only learns about on a later launch: a crash, or a kill by the OS, such as a watchdog or memory termination. Three places report it:

- The crash handler, SentryCrash in V9 and KSCrash in V10, records the crashes it can catch, together with the app's state.
- MetricKit reports crashes and kills by the OS on a later launch: a crash diagnostic with the exception and termination reason, such as `0x8badf00d` for the watchdog, or, on iOS 27 and later, a memory exception diagnostic.
- The watchdog termination integration reports every foreground termination that nothing else explains as a `WatchdogTermination` without a stack trace. Some of these are crashes the crash handler couldn't record.

Today they don't know about each other. Enabling MetricKit crash diagnostics sends every crash MetricKit reports in addition to the crash handler's report, and a watchdog termination has no stack trace even when MetricKit has one. See [#2627](https://github.com/getsentry/sentry-cocoa/issues/2627) and [#7799](https://github.com/getsentry/sentry-cocoa/issues/7799).

We decided to treat the crash handler and MetricKit as parallel event sources for every run that ended fatally: crashes, watchdog and memory terminations and any other unexpected kill. Each source reports what it knows about a run, and the SDK links the reports through a run ID and merges them on the device into one event. Neither source replaces the other: the crash handler can't see a termination by the OS, such as a watchdog or memory termination, and MetricKit can't record the app's state.

### Event sources and the core SDK

The crash handler, MetricKit and the watchdog termination integration are event sources. A source only reports what it knows about how a run ended, and it doesn't depend on which other sources exist. Every report carries the ID of the run it describes, when the source can tell. Matching and merging happen in one place, between the sources and the core SDK. The core SDK, which is the hub, client, scope and transport, receives the merged event like any other fatal event and doesn't know which sources contributed to it. Replacing a source, such as SentryCrash with KSCrash or the watchdog heuristic with MetricKit, or adding a new one, then doesn't change the core SDK.

### Matching the reports of a run

MetricKit doesn't give diagnostics an identifier, so the reports of a run are linked through a run ID, a UUID the SDK creates once per launch. The run ID is the SDK's own, not the crash handler's, so it exists in V9 and V10 alike and doesn't depend on when the crash handler installs. Every source stores it at launch where it can read it back when it reports on that run:

- The crash handler writes it into the user info of SentryCrash and KSCrash, which both store it in the crash report. The report processor reads it back when the report is sent.
- The watchdog termination integration stores it in `SentryAppState`, which already describes the previous run.
- MetricKit can't store anything, so the SDK encodes the run ID into the process in a way that shows up in the diagnostic. Two mechanisms exist, and a diagnostic uses the first that applies:

| Matching                                | Available                                                                |
| --------------------------------------- | ------------------------------------------------------------------------ |
| The run ID from reported states         | iOS and macOS 27 and later                                               |
| The run ID from the thread crumb        | Every version, for diagnostics that carry the call stacks of all threads |
| None, diagnostics keep today's behavior | Everything else                                                          |

**Run ID from reported states.** On iOS and macOS 27 and later, the SDK reports a state in its own `StateReporting` domain at launch, with the run ID as stable metadata, and creates its `MetricManager` with that domain in `enabledStateReportingDomains`. MetricKit lists the reported states in each diagnostic's `DiagnosticReport.Environment.states`, so a diagnostic that carries a recorded run ID belongs to that run. State reporting is unavailable on visionOS.

**Run ID from the thread crumb.** A thread crumb encodes a short message into the call stack of a parked thread: each character maps to its own function, and the functions call each other in the order of the message. A MetricKit crash diagnostic holds the call stacks of all threads, so it carries the message with it. At launch, the SDK parks a thread that spells the run ID and stores the hash of the frame addresses with the run ID. A diagnostic whose call stack tree contains a thread with these frames belongs to that run, which needs no symbolication on the device. The thread crumb needs neither state reporting nor the process ID, so it also covers visionOS and the versions before iOS 17 and macOS 14. It costs one parked thread per process. The SDK implements the thread crumb itself, modeled on KSCrash's `KSCrashThreadcrumb`, so that V9 and V10 share one encoder and decoder. KSCrash only encodes its own run ID inside its MetricKit monitor, which the SDK doesn't use.

A diagnostic without a run ID is sent as its own event, as today: on iOS 15 and 16, where neither mechanism exists, when the thread crumb didn't arrive intact, and on the first launch after an update, when the previous run has no run ID yet. That can duplicate an event the crash handler already sent, which we accept, because dropping the diagnostic could lose a crash. The signal and exception type aren't used for matching, because a watchdog or memory termination has no signal the SDK could have recorded.

MetricKit can deliver a diagnostic after more than one launch. The SDK keeps a small record of the last few runs that ended fatally, with their run ID and how the SDK reported them, and removes entries after seven days. A diagnostic that matches no entry is handled as today.

### Merging the reports of a run

The SDK merges on the device, because Sentry can't merge or update events after they are sent. For each run that ended fatally, by a crash or by a kill by the OS, it sends one event, built from what the sources reported:

| Crash handler | Watchdog termination integration | MetricKit                                     | Event                                                        |
| ------------- | -------------------------------- | --------------------------------------------- | ------------------------------------------------------------ |
| Crash report  | Nothing                          | Crash diagnostic                              | The crash handler's event                                    |
| Nothing       | Watchdog termination             | Matching crash or memory exception diagnostic | The watchdog termination event, enriched with the diagnostic |
| Nothing       | Watchdog termination             | Nothing before the deadline                   | The watchdog termination event, unchanged                    |
| Nothing       | Nothing                          | Crash diagnostic                              | The MetricKit event, as today                                |

When the crash handler reported the matching run, a MetricKit crash diagnostic of that run doesn't create a second event, even with `.crash` in `enabledDiagnosticReports`. Hang, CPU, disk write, app launch and memory exception diagnostics always create their own event, because the crash handler doesn't report them.

**Regular crashes.** A crash handler report and a MetricKit crash diagnostic describe the same crash when they belong to the same run:

- At launch, the crash handler's report carries the run ID it was written with, so the SDK adds that run to the record as reported by the crash handler when the report is processed. This doesn't depend on either report format beyond the user info both crash handlers store.
- A run has at most one crash handler report and one MetricKit crash diagnostic, so matching the run is enough. The signal, exception type and stack trace aren't compared, because a watchdog or memory termination has no signal to compare with.
- The crash handler's event is sent at launch, before MetricKit delivers the diagnostic, and isn't enriched with it. The crash handler's report holds the app's state, so it stays the event that is sent.
- A crash the crash handler missed while the app was in the background has no crash report and no watchdog termination event, so its run isn't in the record. The MetricKit crash diagnostic stays unmatched and is captured as today when `.crash` is enabled, which keeps a crash that would otherwise be lost.

### Timing

The sources report at different times: the crash handler and the watchdog termination integration at launch, and MetricKit afterwards. A crash handler event already has its stack trace and the app's state, so it is sent at launch. A watchdog termination event has no stack trace, so when the MetricKit integration is running on a version that can match diagnostics, the SDK holds it instead of sending it right away:

- The event is built at launch as today, with the previous run's breadcrumbs, scope data and timestamp, and stored to disk with the previous run's run ID, its crashed session and a deadline.
- When a matching crash or memory exception diagnostic arrives, the SDK enriches the stored event and sends it. MetricKit diagnostics that don't match stay unaffected.
- When the deadline passes or the app moves to the background, the SDK sends the stored event unchanged. A stored event that's still on disk at the next launch is sent then, so a quick relaunch never loses it.
- Without a running MetricKit integration, or on older versions, the event is sent right away as today.

The deadline starts at 30 seconds and is internal. Dogfooding measures how long MetricKit takes to deliver diagnostics after a launch, and the value is adjusted to that. MetricKit doesn't promise when, or whether, it delivers a diagnostic: it can arrive on a later launch or not at all, so the deadline caps the delay regardless.

MetricKit delivers diagnostics to the app independently of the "Share with App Developers" setting, which only controls what reaches Apple and the Xcode Organizer. Apple engineers confirmed this, and it matches the fact that Apple's MetricKit documentation and sessions never mention the setting while the Organizer sessions do. It isn't documented, so dogfooding checks it on a device with the setting off.

### Enriching the watchdog termination event

The enriched event keeps everything the watchdog termination event had: the previous run's breadcrumbs, user, tags, extras, contexts, fingerprint, timestamp and session. The diagnostic adds its threads, debug images and the termination reason. Whether the event stays a watchdog termination depends on the diagnostic:

- A crash diagnostic with the watchdog termination reason, or a memory exception diagnostic, confirms the watchdog termination. The event keeps its `WatchdogTermination` type and mechanism and gets the diagnostic's stack trace and termination reason.
- Any other crash diagnostic means the crash handler missed a crash. The event is sent as an `MXCrashDiagnostic` crash, like an enabled MetricKit crash diagnostic, but with the previous run's scope data.

Watchdog terminations that get a stack trace group by that stack trace instead of falling into one group. We accept this, because one group for all watchdog terminations isn't actionable.

A MetricKit crash diagnostic for a background run, which the watchdog termination integration doesn't report, is captured as today when `.crash` is enabled. It gets the previous run's scope data only when it matches the run directly before the current one, because the SDK keeps scope data for that run only.

### Sessions

The release health status doesn't change. The previous run's session already ends as crashed when the SDK detects a watchdog termination. Today it waits in a single location on disk until `captureFatalEvent` attaches it to the first fatal event. A held event can't rely on that location: when the app crashes during the hold, the next launch overwrites the crashed session with the one of the crashed run, and the crash handler's event takes it. The held event would then be sent without its session, and release health would miss a crashed session. So when the SDK holds the event, it moves the crashed session out of that location and stores it with the event. Both are sent together, whether the diagnostic arrives, the deadline passes or the next launch sends the stored event. When the matching diagnostic shows a missed crash instead of a watchdog termination, the session stays crashed. MetricKit events that don't match a stored watchdog termination are still captured as regular events, so they don't change the current session.

### V9 and V10

Matching and merging are the same in both versions. The run ID, the thread crumb and the reported states belong to the SDK, and the crash handler only has to store the run ID in its user info and keep it in the report, which SentryCrash and KSCrash both do. KSCrash's own run ID in `report.run_id` isn't used. The event sources differ only in the crash handler that converts the stored report.

### Watchdog terminations from MetricKit only

MetricKit reports why the OS terminated the app, with the termination reason and a stack trace. The watchdog termination integration only infers a termination, because nothing else explains why the run ended. In a later change, we plan to report watchdog terminations from MetricKit only and to retire that heuristic. This decision keeps the heuristic and enriches its event, because the MetricKit integration needs iOS 15 or macOS 12, its diagnostics aren't guaranteed to arrive for every termination, and arrive late, while the heuristic reports at the next launch. Dogfooding shows how many watchdog terminations MetricKit confirms, which decides whether the heuristic can go.

### Rejected and deferred alternatives

- **Sending the watchdog termination event right away and a second event for the diagnostic.** Sentry can't merge or update events, so the same termination would show up as two issues.
- **Waiting for MetricKit without a deadline.** MetricKit can deliver a diagnostic on a later launch or never, so a watchdog termination could wait forever.
- **Matching by timestamp only.** MetricKit timestamps describe the payload's window, which can hold several runs.
- **Using KSCrash's run ID.** `kscrash_getRunID` exists in V10 only, is created in `kscrash_install` after the other integrations have started, and KSCrash encodes it into a thread crumb only inside its MetricKit monitor. That monitor would be a second MetricKit subscriber that turns crash diagnostics into KSCrash-format reports without removing duplicates, so the SDK doesn't use it. An SDK-owned run ID works in both versions.
- **The process ID and the run's lifetime as a fallback, deferred.** MetricKit reports the process ID on iOS 17 and macOS 14 and later, so a diagnostic without a run ID could still be matched by the process ID and the time the run was alive. That is a second identity: the SDK would persist the process ID and start time of every run, track when the next run started and resolve reused process IDs. It only pays off for diagnostics whose thread crumb didn't arrive, so it waits until dogfooding shows how often that happens.

### To verify during dogfooding

- Whether crash and memory exception diagnostics carry the reported states, and whether one diagnostic can carry the states of several runs.
- How `enabledStateReportingDomains` behaves when the app creates its own `MetricManager` with other domains.
- That the Sentry domain doesn't change the metrics read from the full-day entry of metric reports.
- Whether the thread crumb's frames arrive intact in crash diagnostics, including those of watchdog terminations, and which other diagnostics carry the call stacks of all threads. How often they don't decides whether the process ID fallback is needed.
- How long MetricKit takes to deliver diagnostics after a launch, which decides the deadline.
- That crash diagnostics arrive on a device with "Share with App Developers" turned off, and how many watchdog terminations of the heuristic MetricKit confirms, which decides whether the heuristic can be retired.

Related links:

- [MetricKit crash fallback (#2627)](https://github.com/getsentry/sentry-cocoa/issues/2627)
- [Watchdog termination stack traces (#7799)](https://github.com/getsentry/sentry-cocoa/issues/7799)
- [Design issue (#9277)](https://github.com/getsentry/sentry-cocoa/issues/9277)

## 43. Compile SDK test support under `DEBUG`

Date: November 13, 2026
Contributors: @philprime, @denrase, @noahsmartin, @itaybre

Running the package tests from Xcode's UI with the `SentrySPM` scheme failed to compile. Many tests use SDK helpers, test-only initializers, and conditionally stripped protocols that were gated by `SENTRY_TEST || SENTRY_TEST_CI`. SwiftPM enables these only through the `_SentryTest`/`_SentryTestCI` package traits, and Xcode's package UI can't enable traits for tests ([Swift Forums](https://forums.swift.org/t/how-to-test-package-traits/78039/5)). `swift test --traits` works from the command line, but we want CMD+U, test diamonds, and the debugger in Xcode. The package-workspace migration ([#9601](https://github.com/getsentry/sentry-cocoa/pull/9601)) kept the existing test flags on purpose so the migration changed as little as possible, and its command-line workflow didn't hit the Xcode limitation.

Short term, SDK test support compiles under `DEBUG`. [#9627](https://github.com/getsentry/sentry-cocoa/pull/9627) adds `DEBUG` to the existing guards and runs the `SentrySPM` Test action in Debug. [#9624](https://github.com/getsentry/sentry-cocoa/pull/9624) then makes `DEBUG` the only condition and removes `SENTRY_TEST`, `SENTRY_TEST_CI`, their package traits, and the Test/TestCI build configurations. One condition for local Xcode runs, package tests, and CI means fewer ways the same code can compile and behave differently. We prefer this over keeping a separate test flag, even though a test flag excludes the hooks from more builds.

We accept that source-based consumers' Debug builds include these test hooks and debug-only behavior, such as synchronous V9 binary-image cache initialization and suppressing the original macOS `_crashOnException:` abort path. Release builds don't include them. See [SwiftPM SDK Tests](TEST.md#swiftpm-sdk-tests).

Long term, test-only code doesn't belong in production targets. `DEBUG` is an interim step, not the target design:

- Test internal or public behavior, not private methods. If a test needs a private method, test it through the behavior that calls it or extract a type that owns it.
- Tests may change interfaces, such as visibility through `@testable import`, but not logic. Don't add branches that make production code behave differently under test.
- Replace test-only initializers, setters, and reset helpers with dependencies injected through [`SentryDependencyContainer`](../Sources/Swift/SentryDependencyContainer.swift) or initializers, following [decision 15](#15-dependency-injection-strategy).
- Remove `DEBUG`-gated test support incrementally after the migration stack lands, starting with helpers that only expose state for assertions.

Related links:

- [Support package tests in Debug (#9627)](https://github.com/getsentry/sentry-cocoa/pull/9627)
- [Remove SDK project test targets (#9613)](https://github.com/getsentry/sentry-cocoa/pull/9613)
- [Use Debug for SDK test support (#9624)](https://github.com/getsentry/sentry-cocoa/pull/9624)

## 44. v9.x Branch

Date: November 24, 2026
Contributors: @philprime, @itaybre

We create the `v9.x` branch and continue V10-only development on `main`, instead of developing both versions on `main` until the V10 release as planned in [decision 40](#40-develop-v10-on-main-then-branch-off-v9).

Converting public Objective-C types to Swift breaks Objective-C++ consumers, as it did in [#4543](https://github.com/getsentry/sentry-cocoa/issues/4543), which led to `SentryObjC`. Moving the React Native SDK to `SentryObjC` doesn't avoid this: React Native wants to move toward Swift, and the change would still break apps that use the supported [manual native initialization](https://docs.sentry.io/platforms/react-native/manual-setup/native-init/). Keeping V9 on `main` would block the Swift migration, so we accept maintaining bug fixes on both branches earlier than planned.

The split happened in these steps:

1. Revert the Swift conversions from recent unstable releases that broke Objective-C++ consumers, including the React Native SDK.
2. Release 9.36.0 from `main`.
3. Create `v9.x` from `main` after that release. Work needed by both versions, such as App Hangs V3, is built on both branches.
4. Restore the reverted conversions on `main`.

From then on, [main](https://github.com/getsentry/sentry-cocoa/tree/main) is for V10 and [v9.x](https://github.com/getsentry/sentry-cocoa/tree/v9.x) is for V9. `main` can take breaking changes, such as the Swift migration, replacing SentryCrash with KSCrash, deleting code only V9 needs, and no longer publishing binary targets. `v9.x` builds, tests, and releases only V9, which keeps SentryCrash. Neither branch keeps the V9/V10 selection flags, traits, or CI for the other version. [Decision 25](#25-v8-branch) still covers `v8.x`.

Related links:

- [Point main README to v9.x releases (#9754)](https://github.com/getsentry/sentry-cocoa/pull/9754)
- [Remove V10 workflows from v9.x (#9776)](https://github.com/getsentry/sentry-cocoa/pull/9776)
- [Retire V10 build and CI selection on v9.x (#9973)](https://github.com/getsentry/sentry-cocoa/pull/9973)

## 45. Use KSCrash RecordingCore for profiler memory checks

Date: December 3, 2026
Contributors: @philprime

`SentryProfiling` depends directly on KSCrash `RecordingCore` for the stack walker's existing memory-readability check. This preserves the check without routing calls through the SDK while another thread may be suspended. We accept the dependency for standalone profiling consumers rather than injecting an SDK callback or reimplementing the check. The SDK owns crash-handler setup, and `SentryNativeUtils` remains independent of KSCrash.

Related links:

- [Native library boundaries](ARCHITECTURE.md#native-library-boundaries)

## 46. Do not namespace the KSCrash dependency

Date: December 7, 2026
Contributors: @NinjaLikesCheez, @philprime, @supervacuus, @christophaigner

We have decided not to pursue shipping a namespaced copy of KSCrash for now. Running two copies of KSCrash in the same process is an unsupported configuration; namespacing can avoid symbol collisions but does not isolate process-wide crash handlers. Given the low demand, we won't take on the cost of maintaining and testing a namespaced KSCrash package.

This decision may be revisited if demand increases.

## 47. Use Renovate for dependency updates

Date: December 7, 2026
Contributors: @philprime

Dependabot added the `dependencies` and `github_actions` labels immediately after opening [#10010](https://github.com/getsentry/sentry-cocoa/pull/10010), despite the `labels: []` opt-out from [#9710](https://github.com/getsentry/sentry-cocoa/pull/9710). The label events triggered competing CI runs. A Testflight run was canceled before it created any jobs, so it did not report the required `Testflight` check. The approved PR could not auto-merge until the workflow was rerun manually. The label behavior matches [an open Dependabot bug](https://github.com/dependabot/dependabot-core/issues/12345).

We choose Renovate rather than adding another workaround for Dependabot's label behavior. Renovate lets us control update scope, scheduling, and approvals in [repository configuration](../renovate.json), without assigning routine labels when dependency PRs are opened. It also covers pre-commit hooks and follows the approach already used by [Sentry Python](https://github.com/getsentry/sentry-python/blob/master/renovate.json) and the [Sentry Android Gradle plugin](https://github.com/getsentry/sentry-android-gradle-plugin/blob/main/renovate.json).

Renovate owns version and security update PRs after the cutover. GitHub's dependency graph and Dependabot alerts remain enabled as the source for vulnerability reports. The Homebrew tooling workflow remains responsible for versions tied to the installed macOS tools. The temporary KSCrash fork stays pinned manually until it can use versioned releases again.

## 48. Track pinned tools and dependencies with Renovate custom managers

Date: December 9, 2026
Contributors: @philprime

This supersedes the tooling part of [decision 47](#47-use-renovate-for-dependency-updates).

The daily `auto-update-tools` workflow installed the latest Homebrew formulas and opened its own PRs for `clang-format`, SwiftLint, and XcodeGen. Several other pins had no updater at all: the dprint plugins, the Ruby used by the hybrid SDK jobs, and the Bazel and `rules_swift` versions of the SwiftLint custom rules.

Renovate now tracks these with [custom managers](https://docs.renovatebot.com/modules/manager/regex/) in [`renovate.json`](../renovate.json), so one Dependency Dashboard lists every pending update and the workflow is removed. The Homebrew tools read their versions from the [Homebrew formula API](https://formulae.brew.sh/docs/api/), so the recorded versions match what `make init` installs and `make check-versions` keeps passing. They update outside the weekly schedule and without approval, because Homebrew already installs the new version. SwiftLint updates `scripts/.swiftlint-version` and `linters/SwiftLintCustomRules/MODULE.bazel` in one PR.

The hybrid SDK Ruby requires approval on the Dependency Dashboard, because it matches the Ruby that sentry-react-native's CI uses. The temporary KSCrash fork stays pinned manually.

## 49. Build V10 XCFrameworks from the Swift package

Date: December 7, 2026
Contributors: @denrase

The [release workflow](RELEASE.md#release-workflow-steps) builds the static and dynamic V10 XCFrameworks from the Swift package. This preserves the V10 asset names and removes the separate [Xcode-project producer](https://github.com/getsentry/sentry-cocoa/issues/7925), including its `WithoutUIKitOrAppKit` binaries. [API generation](BUILD.md#public-api-generation) uses the same package as the release. The [pre-switch checks](https://github.com/getsentry/sentry-cocoa/pull/10018) verified that existing static consumers can keep their imports and linker settings.

## 50. Remove the SDK Xcode project

Date: December 8, 2026
Contributors: @denrase

With [release packaging](https://github.com/getsentry/sentry-cocoa/pull/10022) and SDK tests already using SwiftPM, we [removed `Sentry.xcodeproj`](https://github.com/getsentry/sentry-cocoa/pull/10031) to avoid maintaining a second set of SDK targets and build settings. SDK builds and analysis now use the same source package as consumers.

We kept `Sentry.xcworkspace` so contributors can work on the package and sample apps together without making builds or tests depend on it. See [Build Configuration](BUILD.md).
