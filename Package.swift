// swift-tools-version:5.9
// Builds only the platform-independent engine, so its tests run on Linux or macOS without Xcode.
// The iOS app is built from Heft.xcodeproj, which compiles the same Heft/Core files.
import PackageDescription

let package = Package(
    name: "HeftCore",
    targets: [
        .target(name: "HeftCore", path: "Heft/Core"),
        .executableTarget(name: "bench", dependencies: ["HeftCore"], path: "Sources/bench"),
        .testTarget(name: "HeftCoreTests", dependencies: ["HeftCore"], path: "Tests/HeftCoreTests"),
    ]
)
