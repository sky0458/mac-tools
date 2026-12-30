// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ScrollCapability",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "ScrollProbe", targets: ["ScrollProbe"])],
    targets: [
        .target(name: "ScrollProbeRules"),
        .executableTarget(name: "ScrollProbe", dependencies: ["ScrollProbeRules"]),
        .testTarget(name: "ScrollProbeTests", dependencies: ["ScrollProbeRules"]),
    ],
    swiftLanguageModes: [.v6]
)
