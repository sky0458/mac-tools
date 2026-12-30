// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MenuBarCapability",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "MenuBarProbe", targets: ["MenuBarProbe"])],
    targets: [
        .target(name: "ProbeRules"),
        .executableTarget(name: "MenuBarProbe", dependencies: ["ProbeRules"]),
        .testTarget(name: "ProbeRulesTests", dependencies: ["ProbeRules"]),
    ],
    swiftLanguageModes: [.v6]
)
