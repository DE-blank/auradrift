import Foundation
import simd

import AudioReactivity
import ClipAnalysis

/// Byte-aligned uniform buffer matching `AmbientUniforms` in `AmbientShader.metal`.
///
/// Layout assumptions (identical in Swift and MSL): `float4`/`SIMD4<Float>` = 16 B
/// aligned to 16 B, `float2`/`SIMD2<Float>` = 8 B aligned to 8 B, `Float` = 4 B,
/// `UInt32` = 4 B. `cloudPhase` + `_padAudio` occupy offsets 120–128 and
/// `audioCloud` occupies offsets 128–144, so `size == stride == 144`.
public struct AmbientUniforms {
    public var gridSize: SIMD2<Float>
    public var baseColor: SIMD4<Float>
    public var accentColor: SIMD4<Float>
    public var edgeColor: SIMD4<Float>
    public var edgeLuminance: Float
    public var particleRatio: Float
    public var flow: SIMD2<Float>
    public var time: Float
    public var glyphCount: UInt32
    public var densityCount: UInt32
    public var edgeDirection: UInt32
    public var ambientIntensity: Float = 1.0
    public var ambientMode: UInt32 = 0
    public var hasVideo: UInt32 = 0
    public var isLightTheme: UInt32 = 0
    public var hueShiftRadians: Float = 0.0
    public var colorizeStrength: Float = 0.0
    public var cloudPhase: Float = 0.0
    public var _padAudio: Float = 0.0
    public var audioCloud: SIMD4<Float> = .zero

    public init(
        gridSize: SIMD2<Float>,
        baseColor: SIMD4<Float>,
        accentColor: SIMD4<Float>,
        edgeColor: SIMD4<Float>,
        edgeLuminance: Float,
        particleRatio: Float,
        flow: SIMD2<Float>,
        time: Float,
        glyphCount: UInt32,
        densityCount: UInt32,
        edgeDirection: UInt32,
        ambientIntensity: Float = 1.0,
        ambientMode: UInt32 = 0,
        hasVideo: UInt32 = 0,
        isLightTheme: UInt32 = 0,
        hueShiftRadians: Float = 0.0,
        colorizeStrength: Float = 0.0,
        cloudPhase: Float? = nil,
        audioCloud: SIMD4<Float> = .zero
    ) {
        self.gridSize = gridSize
        self.baseColor = baseColor
        self.accentColor = accentColor
        self.edgeColor = edgeColor
        self.edgeLuminance = edgeLuminance
        self.particleRatio = particleRatio
        self.flow = flow
        self.time = time
        self.glyphCount = glyphCount
        self.densityCount = densityCount
        self.edgeDirection = edgeDirection
        self.ambientIntensity = ambientIntensity
        self.ambientMode = ambientMode
        self.hasVideo = hasVideo
        self.isLightTheme = isLightTheme
        self.hueShiftRadians = hueShiftRadians
        self.colorizeStrength = colorizeStrength
        self.cloudPhase = cloudPhase ?? time
        self._padAudio = 0.0
        self.audioCloud = audioCloud
    }

    /// Convenience initializer building uniforms from an `AmbientProfile`, the
    /// `EdgeProfile` inherited from the main display, and the `FacingEdge` of the
    /// ambient monitor (encoded into `edgeDirection`). Falls back to neutral
    /// dark-blue defaults when `profile` is nil.
    public init(
        gridSize: SIMD2<Float>,
        profile: AmbientProfile?,
        inheritedEdge: EdgeProfile?,
        facingEdge: AmbientEdgeRouting.FacingEdge,
        time: Float,
        glyphCount: Int,
        densityCount: Int,
        ambientIntensity: Float = 1.0,
        ambientMode: ResolvedAmbientMode = .nebula,
        hasVideo: Bool = false,
        theme: ResolvedRenderTheme = .dark,
        colorAdjustment: ColorAdjustment = .identity,
        cloudPhase: Float? = nil,
        audioSignal: AudioCloudSignal = .zero
    ) {
        let rawBase: RGBColor
        let rawAccent: RGBColor
        let rawEdge: RGBColor
        let edgeLuminance: Float
        let particleRatio: Float
        let flow: SIMD2<Float>

        if let profile {
            rawBase = profile.baseColor
            rawAccent = profile.accents.first ?? profile.baseColor
            rawEdge = inheritedEdge?.color ?? profile.baseColor
            edgeLuminance = inheritedEdge?.luminance ?? 0
            particleRatio = profile.particleRatio
            flow = SIMD2<Float>(profile.flow.dx, profile.flow.dy)
        } else {
            rawBase = RGBColor(r: 0.03, g: 0.05, b: 0.10)
            rawAccent = RGBColor(r: 0.14, g: 0.30, b: 0.44)
            rawEdge = inheritedEdge?.color ?? .black
            edgeLuminance = inheritedEdge?.luminance ?? 0
            particleRatio = 0.2
            flow = SIMD2<Float>(0.0, -0.15)
        }

        let base = colorAdjustment.resolveBase(defaultColor: rawBase)
        let accent = colorAdjustment.resolveAccent(defaultColor: rawAccent)
        let edge = colorAdjustment.resolveEdge(defaultColor: rawEdge)

        // Audio reactivity is strictly restricted to Nebula mode.
        let isNebula = (ambientMode == .nebula)
        let effectiveAudio = isNebula ? audioSignal.simd4 : .zero
        let effectivePhase = isNebula ? (cloudPhase ?? time) : time

        self.init(
            gridSize: gridSize,
            baseColor: Self.color(base),
            accentColor: Self.color(accent),
            edgeColor: Self.color(edge),
            edgeLuminance: edgeLuminance,
            particleRatio: particleRatio,
            flow: flow,
            time: time,
            glyphCount: UInt32(glyphCount),
            densityCount: UInt32(densityCount),
            edgeDirection: facingEdge.rawValue,
            ambientIntensity: ambientIntensity,
            ambientMode: ambientMode.rawValue,
            hasVideo: hasVideo ? 1 : 0,
            isLightTheme: theme.rawValue,
            hueShiftRadians: colorAdjustment.hueShiftRadians,
            colorizeStrength: colorAdjustment.colorizeStrength,
            cloudPhase: effectivePhase,
            audioCloud: effectiveAudio
        )
    }

    private static func color(_ color: RGBColor) -> SIMD4<Float> {
        SIMD4<Float>(color.r, color.g, color.b, 1.0)
    }
}
