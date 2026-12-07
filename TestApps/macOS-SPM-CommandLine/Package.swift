// swift-tools-version:5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "macOS-SPM-CommandLine",
    platforms: [.iOS(.v15), .macOS(.v12), .tvOS(.v15), .watchOS(.v9), .visionOS(.v1)],
    dependencies: [
        .package(name: "Sentry", path: "../../distribution/apple-binaries")
    ],
    targets: [
        .executableTarget(
            name: "macOS-SPM-CommandLine",
            dependencies: [.product(name: "Sentry-Static", package: "Sentry")],
            swiftSettings: [
                .unsafeFlags(["-warnings-as-errors"])
            ])
    ]
)
