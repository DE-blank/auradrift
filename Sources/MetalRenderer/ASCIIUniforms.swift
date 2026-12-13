import Foundation
import simd

import ClipAnalysis

/// Byte-aligned uniform buffer matching `ASCIIUniforms` in `ASCIIShader.metal`.
///
/// Layout assumptions (identical in Swift and MSL): `float4`/`SIMD4<Float>` = 16 B
/// aligned to 16 B, `float2`/`SIMD2<Float>` = 8 B aligned to 8 B, `Float` = 4 B,
/// `UInt32` = 4 B. Total size == stride == 128.
public struct ASCIIUniforms {
    public var viewportSize: SIMD2<Float>
    public var gridSize: SIMD2<Float>
    public var videoScale: SIMD2<Float>
    public var videoOffset: SIMD2<Float>
    public var glyphCount: UInt32
    public var densityCount: UInt32
    public var hasVideo: UInt32
    public var edgeThreshold: Float
    public var contrastBoost: Float
    public var time: Float
    public var ambientFlow: SIMD2<Float>
    public var ambientBaseColor: SIMD4<Float>
    public var ambientAccentColor: SIMD4<Float>
    public var ambientParticleRatio: Float
    public var hasAmbient: UInt32
    public var ambientIntensity: Float = 1.0
    public var crossfadeAlpha: Float = 0.0
    public var ambientMode: UInt32 = 0
    public var isLightTheme: UInt32 = 0
    public var _pad1: SIMD2<Float> = .zero

    public init(
        viewportSize: SIMD2<Float>,
        gridSize: SIMD2<Float>,
        videoScale: SIMD2<Float>,
        videoOffset: SIMD2<Float>,
        glyphCount: UInt32,
        densityCount: UInt32,
        hasVideo: UInt32,
        edgeThreshold: Float,
        contrastBoost: Float,
        time: Float,
        ambientProfile: AmbientProfile? = nil,
        ambientIntensity: Float = 1.0,
        crossfadeAlpha: Float = 0.0,
        ambientMode: ResolvedAmbientMode = .nebula,
        theme: ResolvedRenderTheme = .dark
    ) {
        self.viewportSize = viewportSize
        self.gridSize = gridSize
        self.videoScale = videoScale
        self.videoOffset = videoOffset
        self.glyphCount = glyphCount
        self.densityCount = densityCount
        self.hasVideo = hasVideo
        self.edgeThreshold = edgeThreshold
        self.contrastBoost = contrastBoost
        self.time = time
        self.ambientIntensity = ambientIntensity
        self.crossfadeAlpha = crossfadeAlpha
        self.ambientMode = ambientMode.rawValue
        self.isLightTheme = theme.rawValue

        if let profile = ambientProfile {
            let base = profile.baseColor
            let accent = profile.accents.first ?? profile.baseColor
            self.ambientFlow = SIMD2<Float>(profile.flow.dx, profile.flow.dy)
            self.ambientBaseColor = SIMD4<Float>(base.r, base.g, base.b, 1.0)
            self.ambientAccentColor = SIMD4<Float>(accent.r, accent.g, accent.b, 1.0)
            self.ambientParticleRatio = profile.particleRatio
            self.hasAmbient = 1
        } else {
            self.ambientFlow = .zero
            self.ambientBaseColor = .zero
            self.ambientAccentColor = .zero
            self.ambientParticleRatio = 0
            self.hasAmbient = 0
        }
    }
}
