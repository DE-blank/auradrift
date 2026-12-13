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
            name: "DisplayTopology",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "DisplayTopologyTests",
            dependencies: ["DisplayTopology"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .target(
            name: "ClipAnalysis",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "ClipAnalysisTests",
            dependencies: ["ClipAnalysis"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .target(
            name: "MetalRenderer",
            dependencies: ["DisplayTopology", "ClipAnalysis"],
            resources: [
                .copy("Resources/ASCIIShader.metal"),
                .copy("Resources/AmbientShader.metal")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "WallpaperApp",
            dependencies: ["MetalRenderer", "DisplayTopology", "ClipAnalysis"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "MetalRendererTests",
            dependencies: ["MetalRenderer", "ClipAnalysis", "DisplayTopology"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
