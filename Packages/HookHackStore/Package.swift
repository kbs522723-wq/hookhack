// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HookHackStore",
    platforms: [.iOS("26.0"), .macOS("15.0")],
    products: [.library(name: "HookHackStore", targets: ["HookHackStore"])],
    dependencies: [.package(path: "../HookHackCore")],
    targets: [
        .target(name: "HookHackStore", dependencies: ["HookHackCore"],
                linkerSettings: [.linkedLibrary("sqlite3")]),
        .testTarget(name: "HookHackStoreTests", dependencies: ["HookHackStore", "HookHackCore"])
    ],
    swiftLanguageModes: [.v6]
)
