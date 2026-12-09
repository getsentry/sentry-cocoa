// swift-tools-version:6.1

import Foundation
import PackageDescription

// POC_OBJC_TRAIT=1 enables the trait on the Sentry dependency.
// POC_USE_OBJC=1 makes the consumers reference the SentryObjC API.
let enableTrait = ProcessInfo.processInfo.environment["POC_OBJC_TRAIT"] == "1"
let useObjC = ProcessInfo.processInfo.environment["POC_USE_OBJC"] == "1"

let package = Package(
    name: "SPM-ObjC-Trait",
    platforms: [.macOS(.v12)],
    dependencies: [
        .package(name: "Sentry", path: "../..", traits: enableTrait ? ["ObjC"] : [.defaults])
    ],
    targets: [
        .executableTarget(
            name: "SwiftConsumer",
            dependencies: [.product(name: "Sentry", package: "Sentry")],
            swiftSettings: useObjC ? [.define("POC_USE_OBJC")] : []
        ),
        .executableTarget(
            name: "ObjCConsumer",
            dependencies: [.product(name: "Sentry", package: "Sentry")],
            cSettings: [.unsafeFlags(["-fno-modules"])] + (useObjC ? [.define("POC_USE_OBJC", to: "1")] : [])
        ),
        .executableTarget(
            name: "ObjCModulesConsumer",
            dependencies: [.product(name: "Sentry", package: "Sentry")]
        )
    ],
    swiftLanguageModes: [.v5]
)
