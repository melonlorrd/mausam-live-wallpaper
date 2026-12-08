// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "mausam-live-wallpaper",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "mausam", targets: ["Mausam"])
    ],
    targets: [
        .executableTarget(
            name: "Mausam",
            path: "Sources/Mausam",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "MausamTests",
            dependencies: ["Mausam"],
            path: "Tests/MausamTests",
            resources: [.copy("Fixtures")]
        ),
    ]
)
