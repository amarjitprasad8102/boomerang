// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Boomerang",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Boomerang", path: "Sources/Boomerang"),
        .testTarget(name: "BoomerangTests", dependencies: ["Boomerang"], path: "Tests"),
    ]
)
