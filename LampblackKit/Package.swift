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
        // Icon generation walks every pixel of 1024 px images, which unoptimized code does about
        // 30 times slower, so Debug builds of the app compile the kit optimized too.
        .target(name: "LampblackKit", resources: [.copy("Resources/LogoModel.mlmodelc")],
                swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]),
        .executableTarget(name: "lampblack-cli", dependencies: ["LampblackKit"]),
        .testTarget(name: "LampblackKitTests", dependencies: ["LampblackKit"]),
    ]
)
