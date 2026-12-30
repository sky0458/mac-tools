// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KeyboardCapability",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "KeyboardProbe", targets: ["KeyboardProbe"])],
    targets: [
        .target(name: "KeyboardProbeRules"),
        .target(
            name: "KeyboardHIDBridge",
            linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("Foundation")]
        ),
        .executableTarget(name: "KeyboardProbe", dependencies: [
            "KeyboardProbeRules", .target(name: "KeyboardHIDBridge", condition: .when(platforms: [.macOS])),
        ]),
        .testTarget(name: "KeyboardProbeRulesTests", dependencies: ["KeyboardProbeRules"]),
    ],
    swiftLanguageModes: [.v6]
)
