// swift-tools-version: 6.0
import PackageDescription

// Builds Resources/land_sdf.png and Resources/night_lights.png (docs/assets.md). No dependencies.
let package = Package(
    name: "AssetBuilder",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "AssetBuilderCore", swiftSettings: [.swiftLanguageMode(.v6)]),
        .executableTarget(name: "AssetBuilder", dependencies: ["AssetBuilderCore"], swiftSettings: [.swiftLanguageMode(.v6)]),
        .testTarget(name: "AssetBuilderCoreTests", dependencies: ["AssetBuilderCore"]),
    ]
)
