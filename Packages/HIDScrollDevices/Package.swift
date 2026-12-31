// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HIDScrollDevices",
    platforms: [.macOS(.v14)],
    products: [.library(name: "HIDScrollDevices", targets: ["HIDScrollDevices"])],
    targets: [.target(name: "HIDScrollDevices")],
    swiftLanguageModes: [.v6]
)
