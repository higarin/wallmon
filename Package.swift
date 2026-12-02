// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "wallmon",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "WallmonCore"),
        .executableTarget(name: "wallmon", dependencies: ["WallmonCore"]),
        .testTarget(name: "WallmonCoreTests", dependencies: ["WallmonCore"]),
    ]
)
