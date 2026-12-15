// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "auradrift",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "MetalRenderer", targets: ["MetalRenderer"]),
        .library(name: "AuradriftSaver", type: .static, targets: ["AuradriftSaver"]),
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
            name: "PowerGuard",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "PowerGuardTests",
            dependencies: ["PowerGuard"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .target(
            name: "AudioReactivity",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedFramework("Accelerate"),
                .linkedFramework("CoreAudio")
            ]
        ),
        .testTarget(
            name: "AudioReactivityTests",
            dependencies: ["AudioReactivity"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .target(
            name: "MetalRenderer",
            dependencies: ["DisplayTopology", "ClipAnalysis", "PowerGuard", "AudioReactivity"],
            resources: [
                .copy("Resources/ASCIIShader.metal"),
                .copy("Resources/AmbientShader.metal")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .target(
            name: "LockScreenSupport",
            dependencies: ["ClipAnalysis", "DisplayTopology", "MetalRenderer", "PowerGuard"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .target(
            name: "AuradriftSaver",
            dependencies: ["MetalRenderer", "ClipAnalysis", "DisplayTopology", "PowerGuard", "LockScreenSupport"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedFramework("ScreenSaver")
            ]
        ),
        .executableTarget(
            name: "WallpaperApp",
            dependencies: ["MetalRenderer", "DisplayTopology", "ClipAnalysis", "PowerGuard", "LockScreenSupport", "AudioReactivity"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "MetalRendererTests",
            dependencies: ["MetalRenderer", "ClipAnalysis", "DisplayTopology", "PowerGuard"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "LockScreenSupportTests",
            dependencies: ["LockScreenSupport", "ClipAnalysis", "DisplayTopology", "MetalRenderer", "PowerGuard"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
