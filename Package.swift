// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacTools",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "MacTools", targets: ["MacTools"])],
    dependencies: [
        .package(path: "Packages/HIDScrollDevices"),
        .package(path: "Packages/KeyboardHID"),
    ],
    targets: [
        .target(name: "MacToolsCore", dependencies: [
            .product(name: "KeyboardMappingRules", package: "KeyboardHID"),
        ]),
        .target(name: "MenuBarVisibilityBridge",
                cSettings: [.unsafeFlags(["-fobjc-arc"], .when(platforms: [.macOS]))],
                linkerSettings: [.linkedFramework("Foundation", .when(platforms: [.macOS]))]),
        .executableTarget(name: "MacTools", dependencies: [
            "MacToolsCore",
            .target(name: "MenuBarVisibilityBridge", condition: .when(platforms: [.macOS])),
            .product(name: "HIDScrollDevices", package: "HIDScrollDevices", condition: .when(platforms: [.macOS])),
            .product(name: "KeyboardHIDBridge", package: "KeyboardHID", condition: .when(platforms: [.macOS])),
            .product(name: "KeyboardMappingRules", package: "KeyboardHID"),
        ]),
        .testTarget(name: "MacToolsCoreTests", dependencies: [
            "MacToolsCore",
            .product(name: "KeyboardMappingRules", package: "KeyboardHID"),
        ]),
    ],
    swiftLanguageModes: [.v6]
)
