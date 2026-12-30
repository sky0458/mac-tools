// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ScrollCapability",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ScrollProbe", targets: ["ScrollProbe"]),
        .executable(name: "RemoteSessionProbe", targets: ["RemoteSessionProbe"]),
    ],
    targets: [
        .target(name: "ScrollProbeRules"),
        .target(name: "SessionTapProbe"),
        .target(name: "RemoteProbeRules"),
        .executableTarget(name: "ScrollProbe", dependencies: ["ScrollProbeRules", "SessionTapProbe"]),
        .executableTarget(name: "RemoteSessionProbe", dependencies: ["RemoteProbeRules", "SessionTapProbe"]),
        .testTarget(name: "ScrollProbeTests", dependencies: ["ScrollProbeRules"]),
        .testTarget(name: "RemoteProbeRulesTests", dependencies: ["RemoteProbeRules"]),
    ],
    swiftLanguageModes: [.v6]
)
