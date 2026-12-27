// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "TheGuard",
    platforms: [.macOS(.v14)],
    products: [.library(name: "TheGuardCore", targets: ["TheGuardCore"])],
    targets: [
        .target(name: "TheGuardCore"),
        .executableTarget(name: "TheGuard", dependencies: ["TheGuardCore"]),
        .testTarget(name: "TheGuardCoreTests", dependencies: ["TheGuardCore"]),
        .testTarget(name: "TheGuardTests", dependencies: ["TheGuard", "TheGuardCore"]),
    ]
)
