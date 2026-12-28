// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SemesterCore",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "SemesterCore", targets: ["SemesterCore"]),
    ],
    targets: [
        .target(name: "SemesterCore"),
        .testTarget(name: "SemesterCoreTests", dependencies: ["SemesterCore"]),
    ]
)
