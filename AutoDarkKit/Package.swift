// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AutoDarkKit",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "AutoDarkKit", targets: ["AutoDarkKit"]),
        .executable(name: "autodark-cli", targets: ["autodark-cli"]),
    ],
    targets: [
        .target(name: "AutoDarkKit"),
        .executableTarget(name: "autodark-cli", dependencies: ["AutoDarkKit"]),
        .testTarget(name: "AutoDarkKitTests", dependencies: ["AutoDarkKit"]),
    ]
)
