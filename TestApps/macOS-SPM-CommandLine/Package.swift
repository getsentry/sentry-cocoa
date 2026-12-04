// swift-tools-version:5.5
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "macOS-SPM-CommandLine",
    platforms: [.macOS(.v12)],
    dependencies: [
        .package(name: "Sentry", path: "../../distribution/apple-binaries")
    ],
    targets: [
        .target(
            name: "macOS-SPM-CommandLine",
            dependencies: [.product(name: "Sentry-Static", package: "Sentry")],
            swiftSettings: [
                .unsafeFlags(["-warnings-as-errors"])
            ])
    ]
)
