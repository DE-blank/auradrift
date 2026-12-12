// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "brunoswallpaper",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "MetalRenderer", targets: ["MetalRenderer"]),
        .executable(name: "WallpaperApp", targets: ["WallpaperApp"])
    ],
    targets: [
        .target(
            name: "MetalRenderer",
            resources: [
                .copy("Resources/ASCIIShader.metal")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "WallpaperApp",
            dependencies: ["MetalRenderer"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "MetalRendererTests",
            dependencies: ["MetalRenderer"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
