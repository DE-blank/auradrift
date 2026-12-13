import Foundation

import ClipAnalysis

/// User-selected ambient fill strategy for side displays and Main letterbox wings.
public enum AmbientMode: String, Codable, CaseIterable, Sendable {
    case auto
    case nebula
    case mirrorWarp
}

/// Concrete shader ambient mode passed as `UInt32` uniform.
public enum ResolvedAmbientMode: UInt32, Sendable, Equatable {
    case nebula = 0
    case mirrorWarp = 1
}

extension AmbientMode {
    public static func resolve(
        preferred: AmbientMode,
        profile: AmbientProfile?,
        luminanceThreshold: Float = 0.28
    ) -> ResolvedAmbientMode {
        switch preferred {
        case .nebula:
            return .nebula
        case .mirrorWarp:
            return .mirrorWarp
        case .auto:
            return (profile?.meanLuminance ?? 0) >= luminanceThreshold ? .mirrorWarp : .nebula
        }
    }
}

/// Pure helper computing crossfade blend alpha and opening-frame index near the end of a clip.
public enum CrossfadeTiming {
    public struct Sample: Equatable, Sendable {
        public let alpha: Float
        public let frameIndex: Int

        public init(alpha: Float, frameIndex: Int) {
            self.alpha = alpha
            self.frameIndex = frameIndex
        }
    }

    public static func sample(
        currentTime: Double,
        duration: Double,
        crossfadeDuration: Double = 0.75,
        frameCount: Int
    ) -> Sample {
        guard frameCount > 0, crossfadeDuration > 0, duration >= crossfadeDuration * 2.5 else {
            return Sample(alpha: 0, frameIndex: 0)
        }
        let fadeStart = duration - crossfadeDuration
        guard currentTime >= fadeStart, currentTime <= duration else {
            return Sample(alpha: 0, frameIndex: 0)
        }
        let t = min(max((currentTime - fadeStart) / crossfadeDuration, 0.0), 1.0)
        let smooth = Float(t * t * (3.0 - 2.0 * t))
        let idx = min(frameCount - 1, max(0, Int((t * Double(frameCount - 1)).rounded())))
        return Sample(alpha: smooth, frameIndex: idx)
    }
}
