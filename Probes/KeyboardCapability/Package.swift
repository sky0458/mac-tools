// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KeyboardCapability",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "KeyboardProbe", targets: ["KeyboardProbe"])],
    dependencies: [.package(path: "../../Packages/KeyboardHID")],
    targets: [
        .executableTarget(name: "KeyboardProbe", dependencies: [
            .product(name: "KeyboardMappingRules", package: "KeyboardHID"),
            .product(name: "KeyboardHIDBridge", package: "KeyboardHID", condition: .when(platforms: [.macOS])),
        ]),
        .testTarget(name: "KeyboardProbeRulesTests", dependencies: [
            .product(name: "KeyboardMappingRules", package: "KeyboardHID"),
        ]),
    ],
    swiftLanguageModes: [.v6]
)
