import Foundation
import simd

import AudioReactivity
import ClipAnalysis

/// Byte-aligned uniform buffer matching `ASCIIUniforms` in `ASCIIShader.metal`.
///
/// Layout assumptions (identical in Swift and MSL): `float4`/`SIMD4<Float>` = 16 B
/// aligned to 16 B, `float2`/`SIMD2<Float>` = 8 B aligned to 8 B, `Float` = 4 B,
/// `UInt32` = 4 B. Total size == stride == 160.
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
    public var hueShiftRadians: Float = 0.0
    public var colorizeStrength: Float = 0.0
    public var audioCloud: SIMD4<Float> = .zero
    public var cloudPhase: Float = 0.0
    public var _padAudio0: Float = 0.0
    public var _padAudio1: SIMD2<Float> = .zero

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
        theme: ResolvedRenderTheme = .dark,
        colorAdjustment: ColorAdjustment = .identity,
        audioSignal: AudioCloudSignal = .zero,
        cloudPhase: Float? = nil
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
        self.hueShiftRadians = colorAdjustment.hueShiftRadians
        self.colorizeStrength = colorAdjustment.colorizeStrength
        let isNebula = (ambientMode == .nebula)
        self.audioCloud = isNebula ? audioSignal.simd4 : .zero
        self.cloudPhase = isNebula ? (cloudPhase ?? time) : time
        self._padAudio0 = 0.0
        self._padAudio1 = .zero

        if let profile = ambientProfile {
            let base = colorAdjustment.resolveBase(defaultColor: profile.baseColor)
            let accent = colorAdjustment.resolveAccent(defaultColor: profile.accents.first ?? profile.baseColor)
            self.ambientFlow = SIMD2<Float>(profile.flow.dx, profile.flow.dy)
            self.ambientBaseColor = SIMD4<Float>(base.r, base.g, base.b, 1.0)
            self.ambientAccentColor = SIMD4<Float>(accent.r, accent.g, accent.b, 1.0)
            self.ambientParticleRatio = profile.particleRatio
            self.hasAmbient = 1
        } else {
            let fallbackBase = colorAdjustment.resolveBase(defaultColor: RGBColor(r: 0.03, g: 0.05, b: 0.10))
            let fallbackAccent = colorAdjustment.resolveAccent(defaultColor: RGBColor(r: 0.25, g: 0.72, b: 0.85))
            self.ambientFlow = .zero
            self.ambientBaseColor = SIMD4<Float>(fallbackBase.r, fallbackBase.g, fallbackBase.b, 1.0)
            self.ambientAccentColor = SIMD4<Float>(fallbackAccent.r, fallbackAccent.g, fallbackAccent.b, 1.0)
            self.ambientParticleRatio = 0
            self.hasAmbient = 0
        }
    }
}
