// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KeyboardHID",
    platforms: [.macOS(.v14)],
    products: [.library(name: "KeyboardHIDBridge", targets: ["KeyboardHIDBridge"])],
    targets: [
        .target(name: "KeyboardHIDBridge", linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("Foundation")]),
    ],
    swiftLanguageModes: [.v6]
)
