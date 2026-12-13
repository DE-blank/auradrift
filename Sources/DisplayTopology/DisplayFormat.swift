import Foundation

/// Coarse physical aspect-ratio bucket of a display.
public enum DisplayFormat: String, Sendable, Equatable, CaseIterable {
    case macBook16x10
    case standard16x9
    case portrait9x16
    case ultrawide21x9
    case superUltrawide32x9
    case unknown

    /// Classifies an aspect ratio against the known targets using relative
    /// deviation (clamped to `tolerance`). Unmatched ratios yield `.unknown`.
    public init(aspectRatio: Double, tolerance: Double = 0.04) {
        let targets: [(DisplayFormat, Double)] = [
            (.macBook16x10, 16.0 / 10.0),
            (.standard16x9, 16.0 / 9.0),
            (.portrait9x16, 9.0 / 16.0),
            (.ultrawide21x9, 21.0 / 9.0),
            (.superUltrawide32x9, 32.0 / 9.0),
        ]

        guard aspectRatio.isFinite, aspectRatio > 0 else {
            self = .unknown
            return
        }

        let limit = max(0.0, tolerance)
        var best: DisplayFormat = .unknown
        var bestDeviation = Double.infinity

        for (format, target) in targets {
            let deviation = abs(aspectRatio - target) / target
            if deviation <= limit, deviation < bestDeviation {
                bestDeviation = deviation
                best = format
            }
        }
        self = best
    }
}
