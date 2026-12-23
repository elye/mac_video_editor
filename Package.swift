// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CutRoom",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "CutRoom", targets: ["CutRoom"])],
    targets: [
        .target(name: "CutRoomCore"),
        .executableTarget(name: "CutRoom", dependencies: ["CutRoomCore"]),
        .testTarget(name: "CutRoomCoreTests", dependencies: ["CutRoomCore"]),
        .testTarget(name: "CutRoomAppTests", dependencies: ["CutRoom", "CutRoomCore"])
    ],
    swiftLanguageModes: [.v5]
)