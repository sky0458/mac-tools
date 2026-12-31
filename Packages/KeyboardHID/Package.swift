// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KeyboardHID",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "KeyboardHIDBridge", targets: ["KeyboardHIDBridge"]),
        .library(name: "KeyboardMappingRules", targets: ["KeyboardMappingRules"]),
    ],
    targets: [
        .target(name: "KeyboardHIDBridge", linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("Foundation")]),
        .target(name: "KeyboardMappingRules"),
    ],
    swiftLanguageModes: [.v6]
)
