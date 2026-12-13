import Foundation
import simd

import ClipAnalysis

/// Byte-aligned uniform buffer matching `AmbientUniforms` in `AmbientShader.metal`.
///
/// Layout assumptions (identical in Swift and MSL): `float4`/`SIMD4<Float>` = 16 B
/// aligned to 16 B, `float2`/`SIMD2<Float>` = 8 B aligned to 8 B, `Float` = 4 B,
/// `UInt32` = 4 B. `ambientIntensity` + `ambientMode` + `hasVideo` + `_pad1` occupy offsets
/// 96–112, so the struct size lands exactly on its 16 B alignment:
/// `size == stride == 112`.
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
        isLightTheme: UInt32 = 0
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
        theme: ResolvedRenderTheme = .dark
    ) {
        let base: RGBColor
        let accent: RGBColor
        let edge: RGBColor
        let edgeLuminance: Float
        let particleRatio: Float
        let flow: SIMD2<Float>

        if let profile {
            base = profile.baseColor
            accent = profile.accents.first ?? profile.baseColor
            edge = inheritedEdge?.color ?? profile.baseColor
            edgeLuminance = inheritedEdge?.luminance ?? 0
            particleRatio = profile.particleRatio
            flow = SIMD2<Float>(profile.flow.dx, profile.flow.dy)
        } else {
            base = RGBColor(r: 0.03, g: 0.05, b: 0.10)
            accent = RGBColor(r: 0.14, g: 0.30, b: 0.44)
            edge = inheritedEdge?.color ?? .black
            edgeLuminance = inheritedEdge?.luminance ?? 0
            particleRatio = 0.2
            flow = SIMD2<Float>(0.0, -0.15)
        }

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
            isLightTheme: theme.rawValue
        )
    }

    private static func color(_ color: RGBColor) -> SIMD4<Float> {
        SIMD4<Float>(color.r, color.g, color.b, 1.0)
    }
}
