// swift-tools-version:6.0
// Pure Foundation package: must build and pass `swift test` on Windows.
import PackageDescription

let package = Package(
    name: "SleepCore",
    products: [
        .library(name: "SleepCore", targets: ["SleepCore"]),
    ],
    targets: [
        .target(name: "SleepCore"),
        .testTarget(name: "SleepCoreTests", dependencies: ["SleepCore"]),
    ]
)
