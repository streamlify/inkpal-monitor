// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MonitorCore",
    platforms: [.macOS(.v14)],
    products: [.library(name: "MonitorCore", targets: ["MonitorCore"])],
    targets: [
        .target(name: "MonitorCore", swiftSettings: [.swiftLanguageMode(.v6)]),
        .testTarget(name: "MonitorCoreTests", dependencies: ["MonitorCore"], swiftSettings: [.swiftLanguageMode(.v6)]),
    ]
)
