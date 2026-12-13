// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "NodeLane",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "NodeLane", targets: ["NodeLane"]),
        .executable(name: "LaneHelper", targets: ["LaneHelper"])
    ],
    targets: [
        .target(name: "LaneCore"),
        .executableTarget(name: "NodeLane", dependencies: ["LaneCore"]),
        .executableTarget(name: "LaneHelper", dependencies: ["LaneCore"]),
        .testTarget(name: "LaneCoreTests", dependencies: ["LaneCore"])
    ]
)
