import Foundation

/// Tuning knobs for `ClipAnalyzer`. All values are sanitized to sane ranges.
public struct ClipAnalyzerConfig: Sendable, Equatable {
    /// Longest edge of the square-ish analysis grid a frame is downsampled to.
    public var sampleGrid: Int
    /// Block size (in sample-grid pixels) used for block-matching flow.
    public var blockSize: Int
    /// Thickness (in sample-grid pixels) of each edge sampling band.
    public var edgeBand: Int
    /// Minimum HSV saturation for a pixel to count as a glowing accent.
    public var minAccentSaturation: Float
    /// Minimum HSV value (brightness) for a pixel to count as a glowing accent.
    public var minAccentValue: Float
    /// Minimum frame difference at which motion counts as relevant.
    public var flowThreshold: Float
    /// Minimum per-cell energy (`maxLuma - meanLuma`) for a sample cell to
    /// count as a particle, before scene-brightness scaling. Clamped to a
    /// tiny positive floor so a zero threshold can't classify every
    /// non-uniform cell as a particle.
    public var particleEnergyThreshold: Float

    public init(
        sampleGrid: Int = 48,
        blockSize: Int = 6,
        edgeBand: Int = 4,
        minAccentSaturation: Float = 0.35,
        minAccentValue: Float = 0.35,
        flowThreshold: Float = 0.04,
        particleEnergyThreshold: Float = 0.15
    ) {
        self.sampleGrid = max(sampleGrid, 1)
        self.blockSize = max(blockSize, 1)
        self.edgeBand = max(edgeBand, 1)
        self.minAccentSaturation = min(max(minAccentSaturation, 0), 1)
        self.minAccentValue = min(max(minAccentValue, 0), 1)
        self.flowThreshold = max(flowThreshold, 0)
        self.particleEnergyThreshold = min(max(particleEnergyThreshold, 0.000_1), 1)
    }

    public static let `default` = ClipAnalyzerConfig()
}
