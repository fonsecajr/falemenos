// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "FaleMenos",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "FaleMenos"),
        .testTarget(name: "FaleMenosTests", dependencies: ["FaleMenos"])
    ]
)
