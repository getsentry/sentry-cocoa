// swift-tools-version:5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "visionOS-SPM",
    platforms: [.visionOS(.v1)],
    products: [
        .executable(name: "visionOS-SPM", targets: ["visionOS-SPM"])
    ],
    dependencies: [
        .package(name: "Sentry", path: "../../distribution/apple-binaries")
    ],
    targets: [
        .executableTarget(
            name: "visionOS-SPM",
            dependencies: [.product(name: "Sentry-Static", package: "Sentry")],
            swiftSettings: [
                .unsafeFlags(["-warnings-as-errors"])
            ])
    ]
)
