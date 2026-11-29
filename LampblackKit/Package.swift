// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LampblackKit",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "LampblackKit", targets: ["LampblackKit"]),
        .executable(name: "lampblack-cli", targets: ["lampblack-cli"]),
    ],
    targets: [
        .target(name: "LampblackKit"),
        .executableTarget(name: "lampblack-cli", dependencies: ["LampblackKit"]),
        .testTarget(name: "LampblackKitTests", dependencies: ["LampblackKit"]),
    ]
)
