// swift-tools-version:5.10

// Builds the SDK from source with whichever `swift` is on PATH. CI uses it to compile the SDK
// with a Swift toolchain that is newer than the Xcode SDK it builds against, such as a
// swift.org Swift 6.4 toolchain with the Xcode 26 SDK.

import PackageDescription

let package = Package(
    name: "macOS-SPM-SwiftToolchain",
    platforms: [
        .macOS(.v12)
    ],
    dependencies: [
        .package(name: "sentry-cocoa", path: "../../")
    ],
    targets: [
        .executableTarget(name: "macOS-SPM-SwiftToolchain", dependencies: [
            .product(name: "SentrySPM", package: "sentry-cocoa")
        ])
    ]
)
