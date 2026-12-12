// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HookHackCore",
    platforms: [
        .iOS("26.0"),
        .macOS("15.0"),
    ],
    products: [
        .library(name: "HookHackCore", targets: ["HookHackCore"]),
    ],
    targets: [
        .target(name: "HookHackCore"),
        .testTarget(name: "HookHackCoreTests", dependencies: ["HookHackCore"]),
    ],
    swiftLanguageModes: [.v6]
)
