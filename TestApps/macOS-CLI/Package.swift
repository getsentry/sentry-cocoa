// swift-tools-version:5.10

import PackageDescription

let package = Package(
    name: "macOS-CLI",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "macOS-CLI", targets: ["macOS-CLI"])
    ],
    dependencies: [
        .package(url: "https://github.com/grpc/grpc-swift.git", exact: "1.24.2"),
        .package(name: "sentry-cocoa", path: "../../")
    ],
    targets: [
        .executableTarget(name: "macOS-CLI", dependencies: [
            .product(name: "GRPC", package: "grpc-swift"),
            .product(name: "Sentry", package: "sentry-cocoa")
        ])
    ],
)
