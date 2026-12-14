import Foundation

/// Compact, deterministic summary of a clip's visual character (~1 KB),
/// used to drive ambient shaders on secondary displays.
public struct AmbientProfile: Sendable, Equatable, Codable {
    /// Weighted average of the muted/dark pixel mass.
    public let baseColor: RGBColor
    /// Up to two dominant glowing accent colors, most dominant first.
    public let accents: [RGBColor]
    /// Per-edge color/luminance profile.
    public let edges: EdgeProfileSet
    /// Dominant motion direction and magnitude.
    public let flow: FlowEstimate
    /// `0` = pure nebula/aura, `1` = pure sparks/particles.
    public let particleRatio: Float
    /// Mean Rec.709 luminance across the analyzed sample grid.
    public let meanLuminance: Float

    public init(
        baseColor: RGBColor,
        accents: [RGBColor],
        edges: EdgeProfileSet,
        flow: FlowEstimate,
        particleRatio: Float,
        meanLuminance: Float
    ) {
        self.baseColor = baseColor
        self.accents = accents
        self.edges = edges
        self.flow = flow
        self.particleRatio = min(max(particleRatio, 0), 1)
        self.meanLuminance = min(max(meanLuminance, 0), 1)
    }

    /// Sensible dark default for empty or degenerate inputs.
    public static let neutral = AmbientProfile(
        baseColor: .black,
        accents: [],
        edges: EdgeProfileSet(
            top: EdgeProfile(color: .black, luminance: 0, variance: 0),
            bottom: EdgeProfile(color: .black, luminance: 0, variance: 0),
            left: EdgeProfile(color: .black, luminance: 0, variance: 0),
            right: EdgeProfile(color: .black, luminance: 0, variance: 0)
        ),
        flow: .zero,
        particleRatio: 0,
        meanLuminance: 0
    )
}
