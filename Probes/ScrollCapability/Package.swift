// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ScrollCapability",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ScrollProbe", targets: ["ScrollProbe"]),
        .executable(name: "RemoteSessionProbe", targets: ["RemoteSessionProbe"]),
    ],
    dependencies: [.package(path: "../../Packages/HIDScrollDevices")],
    targets: [
        .target(name: "ScrollProbeRules"),
        .target(name: "SessionTapProbe"),
        .target(name: "RemoteProbeRules"),
        .executableTarget(name: "ScrollProbe", dependencies: [
            "ScrollProbeRules", "SessionTapProbe",
            .product(name: "HIDScrollDevices", package: "HIDScrollDevices", condition: .when(platforms: [.macOS])),
        ]),
        .executableTarget(name: "RemoteSessionProbe", dependencies: ["RemoteProbeRules", "SessionTapProbe"]),
        .testTarget(name: "ScrollProbeTests", dependencies: ["ScrollProbeRules"]),
        .testTarget(name: "RemoteProbeRulesTests", dependencies: ["RemoteProbeRules"]),
    ],
    swiftLanguageModes: [.v6]
)
