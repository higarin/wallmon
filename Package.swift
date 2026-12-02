// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "wallmon",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "WallmonCore"),
        .target(name: "WallmonUI", dependencies: ["WallmonCore"]),
        .executableTarget(name: "wallmon", dependencies: ["WallmonCore", "WallmonUI"]),
        .testTarget(name: "WallmonCoreTests", dependencies: ["WallmonCore"]),
        .testTarget(name: "WallmonUITests", dependencies: ["WallmonUI"]),
    ]
)
