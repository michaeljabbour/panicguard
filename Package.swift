// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PanicGuard",
    platforms: [.macOS(.v14)],
    products: [.library(name: "PanicGuardCore", targets: ["PanicGuardCore"])],
    targets: [
        .target(name: "PanicGuardCore"),
        .executableTarget(name: "PanicGuard", dependencies: ["PanicGuardCore"]),
        .testTarget(name: "PanicGuardCoreTests", dependencies: ["PanicGuardCore"]),
    ]
)
