// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CameraControl",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "CameraCore"),
        .executableTarget(name: "CameraControl", dependencies: ["CameraCore"]),
        .executableTarget(name: "camera-mcp", dependencies: ["CameraCore"], path: "Sources/CameraMCP"),
        .testTarget(name: "CameraCoreTests", dependencies: ["CameraCore"]),
    ]
)
