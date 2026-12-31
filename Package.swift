// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Shiu",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Shiu"),
        .testTarget(name: "ShiuTests", dependencies: ["Shiu"])
    ]
)
