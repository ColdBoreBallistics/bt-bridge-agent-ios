// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BTBridgeCore",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "BTBridgeCore", targets: ["BTBridgeCore"]),
    ],
    targets: [
        .target(name: "BTBridgeCore"),
        .testTarget(name: "BTBridgeCoreTests", dependencies: ["BTBridgeCore"]),
    ]
)
