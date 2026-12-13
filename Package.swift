// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "NodeLane",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "NodeLane", targets: ["NodeLane"]),
        .executable(name: "LaneHelper", targets: ["LaneHelper"])
    ],
    dependencies: [
        .package(url: "https://github.com/jpsim/Yams.git", exact: "6.2.2")
    ],
    targets: [
        .target(name: "LaneCore"),
        .target(name: "LaneDiscovery", dependencies: ["LaneCore", "Yams"]),
        .executableTarget(name: "NodeLane", dependencies: ["LaneCore", "LaneDiscovery"]),
        .executableTarget(name: "LaneHelper", dependencies: ["LaneCore"]),
        .testTarget(name: "LaneCoreTests", dependencies: ["LaneCore", "LaneDiscovery"])
    ]
)
