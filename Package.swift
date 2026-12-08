// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "mausam-live-wallpaper",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "mausam-live-wallpaper", targets: ["MausamLiveWallpaper"])
    ],
    targets: [
        .executableTarget(
            name: "MausamLiveWallpaper",
            path: "Sources/MausamLiveWallpaper",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "MausamLiveWallpaperTests",
            dependencies: ["MausamLiveWallpaper"],
            path: "Tests/MausamLiveWallpaperTests",
            resources: [.copy("Fixtures")]
        ),
    ]
)
