// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KeyboardCapability",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "KeyboardProbe", targets: ["KeyboardProbe"])],
    dependencies: [.package(path: "../../Packages/KeyboardHID")],
    targets: [
        .target(name: "KeyboardProbeRules"),
        .executableTarget(name: "KeyboardProbe", dependencies: [
            "KeyboardProbeRules",
            .product(name: "KeyboardHIDBridge", package: "KeyboardHID", condition: .when(platforms: [.macOS])),
        ]),
        .testTarget(name: "KeyboardProbeRulesTests", dependencies: ["KeyboardProbeRules"]),
    ],
    swiftLanguageModes: [.v6]
)
