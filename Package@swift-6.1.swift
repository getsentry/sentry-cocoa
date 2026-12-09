// swift-tools-version:6.1

// Package targets and build settings must stay in a single manifest.
// swiftlint:disable file_length

#if canImport(Darwin)
import Darwin.C
#elseif canImport(Glibc)
import Glibc
#elseif canImport(MSVCRT)
import MSVCRT
#endif

import PackageDescription

func envFlag(_ name: String) -> Bool {
    getenv(name).map { String(cString: $0) == "1" } ?? false
}

// Packaging builds only the main SDK graph, never a different SDK implementation.
let buildXCFramework = envFlag("SENTRY_BUILD_XCFRAMEWORK")
let frameworkSwiftSettings: [SwiftSetting] = buildXCFramework ? [.define("SENTRY_BUILD_XCFRAMEWORK")] : []
let frameworkCSettings: [CSetting] = buildXCFramework ? [.define("SENTRY_BUILD_XCFRAMEWORK", to: "1")] : []
let frameworkCxxSettings: [CXXSetting] = buildXCFramework ? [.define("SENTRY_BUILD_XCFRAMEWORK", to: "1")] : []
let kscrashDependencies: [Target.Dependency] = [.product(name: "Recording", package: "KSCrash")]
let kscrashSwiftDependencies: [Target.Dependency] = kscrashDependencies + [
    .product(name: "RecordingCore", package: "KSCrash")
]
let swiftSettings: [SwiftSetting] = [.define("SWIFT_PACKAGE")] + frameworkSwiftSettings
// SwiftPM's defaults do not reach Swift's Clang importer.
let cSettings: [CSetting] = [.define("SWIFT_PACKAGE", to: "1")] + frameworkCSettings
let cxxSettings: [CXXSetting] = [.define("SWIFT_PACKAGE", to: "1")] + frameworkCxxSettings

// Match the wrapper targets' compiler settings in Sentry.xcodeproj.
let objcCompatSwiftSettings: [SwiftSetting] = [
    .enableUpcomingFeature("MemberImportVisibility"),
    .enableUpcomingFeature("DisableOutwardActorInference"),
    .enableUpcomingFeature("GlobalActorIsolatedTypesUsability"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("InferSendableFromCaptures"),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault")
]

var products: [Product] = buildXCFramework ? [] : [
    .library(name: "SentryDistribution", targets: ["SentryDistribution"])
]

var targets: [Target] = buildXCFramework ? [] : [
    .target(name: "SentryDistribution", path: "Sources/SentryDistribution"),
    .testTarget(name: "SentryDistributionTests", dependencies: ["SentryDistribution"], path: "Sources/SentryDistributionTests")
]

products.append(.library(name: "Sentry", targets: ["SentryObjCInternal"]))

products += [
    .library(name: "SentryNativeUtils", type: .static, targets: ["SentryNativeUtils"]),
    .library(name: "SentryProfiling", type: .static, targets: ["SentryProfiling"])
]

// POC(COCOA-1427): in source builds the `Sentry` module name belongs to the umbrella that
// re-exports the Swift SDK and, with the `ObjC` trait, the ObjC wrapper. The wrapper depends on
// the Swift SDK, so the SDK's own Swift module needs a different name. Packaging keeps `Sentry`.
let sentrySwiftModule = buildXCFramework ? "Sentry" : "SentrySwift"

let sentrySwiftTarget: Target = .target(
    name: sentrySwiftModule,
    dependencies: [
        "_SentryPrivate",
        "SentryHeaders", "SentryNativeUtils", "SentryProfiling"
    ] + kscrashSwiftDependencies,
    path: "Sources/Swift",
    cSettings: cSettings,
    swiftSettings: [
        .define("SENTRY_NO_UI_FRAMEWORK", .when(traits: ["NoUIFramework"]))
    ] + swiftSettings
)

let sentryObjCInternalExcludes = [
    "Sentry/SentryDummyPublicEmptyClass.m",
    "Sentry/SentryDummyPrivateEmptyClass.m",
    "Swift",
    "Resources",
    "Configuration",
    "SentryCppHelper",
    "SentryDistribution",
    "SentryDistributionTests",
    "SentryObjC",
    "SentryObjCCompat",
    "SentryUmbrella",
    "SentryTestUtils",
    "SentryTestUtilsObjC",
    "SentryTestUtilsObjCpp",
    "SentryNativeUtils",
    "SentryProfiling"
]

let sentryObjCInternalCSettings: [CSetting] = [
    .headerSearchPath("Sentry"),
    .define("SENTRY_NO_UI_FRAMEWORK", to: "1", .when(traits: ["NoUIFramework"])),
    .define("SENTRY_UI_TEST_SUPPORT", to: "1", .when(traits: ["_SentryInternalUITestSupport"]))
] + cSettings

let sentryPrivateDependencies: [Target.Dependency] = ["SentryHeaders"] + kscrashDependencies

targets += [
    // Shared Objective-C++ utilities only. No Swift sources or Swift target dependencies.
    .target(
        name: "SentryNativeUtils",
        publicHeadersPath: "include"
    ),
    .target(
        name: "SentryProfiling",
        dependencies: ["SentryNativeUtils"],
        publicHeadersPath: "include"
    ),
    // At least one source file is required, therefore we use a dummy class to satisfy the SPM build system
    .target(
        name: "SentryHeaders",
        path: "Sources/Sentry",
        sources: ["SentryDummyPublicEmptyClass.m"],
        publicHeadersPath: "Public",
        cSettings: cSettings
    ),
    .target(
        name: "_SentryPrivate",
        dependencies: sentryPrivateDependencies + ["SentryNativeUtils", "SentryProfiling"],
        path: "Sources/Sentry",
        sources: ["SentryDummyPrivateEmptyClass.m"],
        publicHeadersPath: "include",
        cSettings: cSettings
    ),

    sentrySwiftTarget
]

let sentryObjCInternalDependencies: [Target.Dependency] = [.target(name: sentrySwiftModule), "SentryNativeUtils", "SentryProfiling"] + kscrashDependencies

targets += [
    // The SDK's ObjC/C sources use KSCrash in every source-build configuration.
    .target(
        name: "SentryObjCInternal",
        dependencies: sentryObjCInternalDependencies,
        path: "Sources",
        exclude: sentryObjCInternalExcludes,
        cSettings: sentryObjCInternalCSettings)
]

// Packaging builds only the main SDK. Keep wrapper and test source graphs unchanged;
// they are not part of this XCFramework and retain ordinary source-module imports.
let xcframeworkProducts = products
let xcframeworkTargets = targets

// BEGIN:OBJC_WRAPPER
// POC(COCOA-1427): with package traits, consumers get the wrapper by enabling the `ObjC` trait
// on the `Sentry` product. The standalone product only remains for packaging the
// SentryObjC XCFrameworks, which build from its scheme.
if envFlag("SENTRY_BUILD_OBJC_XCFRAMEWORK") {
    products.append(.library(name: "SentryObjC", targets: ["SentryObjC"]))
}
targets += [
    .target(
        name: "SentryObjCCompat",
        dependencies: ["SentryObjCInternal"],
        path: "Sources/SentryObjCCompat",
        cSettings: cSettings,
        swiftSettings: [
            .define("SENTRY_NO_UI_FRAMEWORK", .when(traits: ["NoUIFramework"]))
        ] + swiftSettings + objcCompatSwiftSettings
    ),
    .target(
        name: "SentryObjC",
        dependencies: ["SentryObjCCompat"],
        path: "Sources/SentryObjC",
        publicHeadersPath: "Public",
        cSettings: [
            .headerSearchPath("Public"),
            .define("SENTRY_NO_UI_FRAMEWORK", to: "1", .when(traits: ["NoUIFramework"]))
        ] + cSettings
    )
]
// POC(COCOA-1427): `import Sentry` resolves to this umbrella. It re-exports the Swift SDK and,
// with the `ObjC` trait, SentryObjC. The wrapper targets are only reachable through the
// trait-conditional dependency, so they are not built without the trait.
targets.append(
    .target(
        name: "Sentry",
        dependencies: [
            .target(name: sentrySwiftModule),
            "SentryObjCInternal",
            .target(name: "SentryObjC", condition: .when(traits: ["ObjC"]))
        ],
        path: "Sources/SentryUmbrella",
        swiftSettings: [
            .define("SENTRY_OBJC_TRAIT", .when(traits: ["ObjC"]))
        ] + swiftSettings
    )
)
if let sentryProductIndex = products.firstIndex(where: { $0.name == "Sentry" }) {
    products[sentryProductIndex] = .library(name: "Sentry", targets: ["SentryObjCInternal", "Sentry"])
}
// END:OBJC_WRAPPER

// POC(COCOA-1427): test-only Swift targets keep writing `import Sentry` and are pointed at the
// SDK's Swift module by the compiler. Unsafe flags are fine here: no product contains these targets.
let sentryTestSwiftSettings: [SwiftSetting] = buildXCFramework ? [] : [
    .unsafeFlags(["-module-alias", "Sentry=SentrySwift"])
]
// Precomputed so Swift 6.1 can type-check the target declarations.
let sentryTestBaseSwiftSettings: [SwiftSetting] = swiftSettings + sentryTestSwiftSettings
let sentryObjCCompatTestSwiftSettings: [SwiftSetting] = sentryTestBaseSwiftSettings + objcCompatSwiftSettings

// Swift 6.1 needs smaller expressions to type-check the test targets.
targets += [
    .target(
        name: "SentryNativeUtilsTestSupport",
        path: "Tests/SentryNativeUtilsTests/Support",
        publicHeadersPath: "include"
    ),
    .testTarget(
        name: "SentryNativeUtilsTests",
        dependencies: ["SentryNativeUtils", "SentryNativeUtilsTestSupport"],
        exclude: ["Support"]
    ),
    .testTarget(
        name: "SentryProfilingTests",
        dependencies: ["SentryProfiling"]
    )
]

targets += [
    .target(
        name: "SentryTestUtilsObjC",
        dependencies: ["SentryObjCInternal", .target(name: sentrySwiftModule), "_SentryPrivate", "SentryHeaders", "SentryTestUtilsObjCpp"],
        // One fixture bundle shared by Swift and Clang tests. Copy preserves nested paths.
        resources: [
            .copy("../../Tests/Fixtures"),
            .copy("../../Tests/SentryTests/Helper/InfoPlist/TestInfoPlist.plist")
        ],
        cSettings: [
            .headerSearchPath("."),
            // Xcode's generated ObjC resource accessor has a non-prototype C function.
            .unsafeFlags(["-Wno-strict-prototypes"]),
            .define("SENTRY_NO_UI_FRAMEWORK", to: "1", .when(traits: ["NoUIFramework"]))
        ] + cSettings,
        linkerSettings: [
            .linkedLibrary("z"),
            // Equality categories have no referenced symbols to pull them out of a static archive.
            .unsafeFlags(["-Xlinker", "-ObjC"])
        ]
    ),
    .target(
        name: "SentryTestUtilsObjCpp",
        dependencies: ["SentryObjCInternal", "_SentryPrivate"],
        cSettings: [
            .define("SENTRY_NO_UI_FRAMEWORK", to: "1", .when(traits: ["NoUIFramework"]))
        ] + cSettings,
        cxxSettings: [
            .define("SENTRY_NO_UI_FRAMEWORK", to: "1", .when(traits: ["NoUIFramework"]))
        ] + cxxSettings,
        linkerSettings: [
            // The profiler mocks use C++ standard-library types such as std::vector.
            .linkedLibrary("c++")
        ]
    )
]
targets += [
    .target(
        name: "SentryTestUtils",
        dependencies: [
            "SentryObjCInternal",
            .target(name: sentrySwiftModule),
            "_SentryPrivate",
            "SentryTestUtilsObjC",
            "SentryTestUtilsObjCpp"
        ],
        cSettings: cSettings,
        swiftSettings: [
            .define("SENTRY_NO_UI_FRAMEWORK", .when(traits: ["NoUIFramework"]))
        ] + swiftSettings
    )
]

// Separate test declarations to stay within Swift 6.1's type-checking budget.
targets += [
    .testTarget(
        name: "SentryTestUtilsTests",
        dependencies: [.target(name: sentrySwiftModule), "SentryTestUtils"],
        exclude: ["Resources"],
        cSettings: cSettings,
        swiftSettings: [
            .define("SENTRY_NO_UI_FRAMEWORK", .when(traits: ["NoUIFramework"]))
        ] + sentryTestBaseSwiftSettings
    ),
    .testTarget(
        name: "SentryObjCCompatTests",
        dependencies: ["SentryObjCCompat", .target(name: sentrySwiftModule), "SentryTestUtils"],
        path: "Tests/SentryObjCCompatTests",
        cSettings: cSettings,
        swiftSettings: [
            .define("SENTRY_NO_UI_FRAMEWORK", .when(traits: ["NoUIFramework"]))
        ] + sentryObjCCompatTestSwiftSettings
    )
]

// SwiftPM cannot mix Swift and Clang test sources in one target.
// Keep the main suite's existing language directories.
targets += [
    .testTarget(
        name: "SentryTests",
        dependencies: [
            .product(name: "Recording", package: "KSCrash"),
            .product(name: "RecordingCore", package: "KSCrash"),
            .target(name: sentrySwiftModule), "_SentryPrivate", "SentryNativeUtils", "SentryProfiling", "SentryTestUtils", "SentryTestUtilsObjC", "SentryTestUtilsObjCpp",
            .product(name: "SentryTestUtilsDynamic", package: "SentryTestUtilsDynamic", condition: .when(platforms: [.iOS, .macCatalyst, .tvOS, .visionOS]))
        ],
        path: "Tests/SentryTests",
        exclude: [
            "ObjC",
            "ObjCpp",
            "Info.plist",
            "Helper/InfoPlist/TestInfoPlist.plist",
            "OptionsInSyncWithDocs/README.md"
        ],
        cSettings: [
            .define("SENTRY_NO_UI_FRAMEWORK", to: "1", .when(traits: ["NoUIFramework"]))
        ] + cSettings,
        swiftSettings: [
            .enableUpcomingFeature("BareSlashRegexLiterals"),
            .define("SENTRY_NO_UI_FRAMEWORK", .when(traits: ["NoUIFramework"]))
        ] + sentryTestBaseSwiftSettings
    )
]
targets += [
    .testTarget(
        name: "SentryTestsObjC",
        dependencies: ["SentryObjCInternal", .target(name: sentrySwiftModule), "_SentryPrivate", "SentryTestUtils", "SentryTestUtilsObjC"],
        path: "Tests/SentryTests/ObjC",
        cSettings: [
            .define("SENTRY_NO_UI_FRAMEWORK", to: "1", .when(traits: ["NoUIFramework"]))
        ] + cSettings
    ),
    .testTarget(
        name: "SentryTestsObjCpp",
        dependencies: ["SentryObjCInternal", "_SentryPrivate", "SentryTestUtilsObjCpp"],
        path: "Tests/SentryTests/ObjCpp",
        cxxSettings: cxxSettings,
        linkerSettings: [.linkedLibrary("c++")]
    )
]

// Public API tests exercise the hand-written ObjC headers, not the Swift compat implementation.
targets += [
    .testTarget(
        name: "SentryObjCTests",
        dependencies: ["SentryObjC"],
        path: "Tests/SentryObjCTests",
        exclude: ["Swift"],
        cSettings: [
            .define("SENTRY_NO_UI_FRAMEWORK", to: "1", .when(traits: ["NoUIFramework"]))
        ] + cSettings
    ),
    .testTarget(
        name: "SentryObjCTestsSwift",
        dependencies: ["SentryObjC", "SentryTestUtils"],
        path: "Tests/SentryObjCTests/Swift",
        cSettings: [
            .define("SENTRY_NO_UI_FRAMEWORK", to: "1", .when(traits: ["NoUIFramework"]))
        ] + cSettings,
        swiftSettings: [
            .define("SENTRY_NO_UI_FRAMEWORK", .when(traits: ["NoUIFramework"]))
        ] + sentryTestBaseSwiftSettings
    )
]

let packageDependencies: [Package.Dependency] = [
    // Test-only: keep this local dependency unreachable from all SDK products.
    .package(
        path: "Tests/SentryTestUtilsDynamic",
        traits: [.trait(name: "NoUIFramework", condition: .when(traits: ["NoUIFramework"]))]
    ),
    .package(
        url: "https://github.com/getsentry/KSCrash.git", revision: "f99a59b1c6425ae2efddf52ff42ad28ddccc3113",
        traits: [.trait(name: "NoUIFramework", condition: .when(traits: ["NoUIFramework"]))]
    )
]

let package = Package(
    name: "Sentry",
    platforms: [.iOS(.v15), .macOS(.v12), .tvOS(.v15), .watchOS(.v9), .visionOS(.v1)],
    products: buildXCFramework ? xcframeworkProducts : products,
    traits: [
        .init(name: "NoUIFramework", description: "Build without UIKit/AppKit/SwiftUI framework linkage. Use for command-line tools or contexts where UI frameworks are unavailable."),
        .init(name: "ObjC", description: "POC: also build and expose the pure Objective-C wrapper (SentryObjC) through the Sentry product."),
        .init(name: "_SentryInternalUITestSupport", description: "Internal support for Sentry's sample UI tests. Do not enable in production.")
    ],
    dependencies: packageDependencies,
    targets: buildXCFramework ? xcframeworkTargets : targets,
    swiftLanguageModes: [.v5],
    cxxLanguageStandard: .cxx14
)
