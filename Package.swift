// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacTools",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "MacTools", targets: ["MacTools"])],
    dependencies: [.package(path: "Packages/HIDScrollDevices")],
    targets: [
        .target(name: "MacToolsCore"),
        .executableTarget(name: "MacTools", dependencies: [
            "MacToolsCore",
            .product(name: "HIDScrollDevices", package: "HIDScrollDevices", condition: .when(platforms: [.macOS])),
        ]),
        .testTarget(name: "MacToolsCoreTests", dependencies: ["MacToolsCore"]),
    ],
    swiftLanguageModes: [.v6]
)
