import Foundation

import ClipAnalysis

/// User-selected rendering appearance for the ASCII canvas and ink mapping.
public enum RenderTheme: String, Codable, CaseIterable, Sendable {
    case auto
    case dark
    case light
}

/// Concrete shader appearance passed as `UInt32` uniform (`0` = dark, `1` = light).
public enum ResolvedRenderTheme: UInt32, Sendable, Equatable {
    case dark = 0
    case light = 1
}

extension RenderTheme {
    public static func resolve(
        preferred: RenderTheme,
        profile: AmbientProfile?,
        luminanceThreshold: Float = 0.42
    ) -> ResolvedRenderTheme {
        switch preferred {
        case .dark:
            return .dark
        case .light:
            return .light
        case .auto:
            return (profile?.meanLuminance ?? 0) >= luminanceThreshold ? .light : .dark
        }
    }
}
