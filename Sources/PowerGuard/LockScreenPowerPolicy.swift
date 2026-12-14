import Foundation

/// User-configurable Lock Screen rendering strategy.
public enum LockScreenMode: String, Codable, CaseIterable, Sendable {
    case off
    case staticOnly
    case liveOnACStaticOnBattery
    case alwaysLive
}

/// Output of `LockScreenPowerPolicy` describing whether the screen saver should
/// run live video and at what frame rate.
public struct LockScreenRenderDecision: Equatable, Sendable {
    public let framesPerSecond: Int
    public let useLiveVideo: Bool

    public init(framesPerSecond: Int, useLiveVideo: Bool) {
        self.framesPerSecond = max(0, framesPerSecond)
        self.useLiveVideo = useLiveVideo
    }
}

/// Pure, headless power policy for Lock Screen / Screen Saver rendering.
///
/// Intentionally ignores `state.isScreenLocked` because the Screen Saver runs
/// *while* the screen is locked.
public enum LockScreenPowerPolicy {
    public static func decision(
        mode: LockScreenMode,
        state: PowerState,
        config: PowerGuardConfig = .default
    ) -> LockScreenRenderDecision {
        if mode == .off || mode == .staticOnly {
            return LockScreenRenderDecision(framesPerSecond: 0, useLiveVideo: false)
        }
        if state.isLowPowerModeEnabled {
            return LockScreenRenderDecision(framesPerSecond: 0, useLiveVideo: false)
        }

        switch mode {
        case .off, .staticOnly:
            return LockScreenRenderDecision(framesPerSecond: 0, useLiveVideo: false)
        case .liveOnACStaticOnBattery:
            if state.source == .ac {
                return LockScreenRenderDecision(framesPerSecond: config.acFPS, useLiveVideo: config.acFPS > 0)
            }
            return LockScreenRenderDecision(framesPerSecond: 0, useLiveVideo: false)
        case .alwaysLive:
            let fps = state.source == .battery ? config.batteryFPS : config.acFPS
            return LockScreenRenderDecision(framesPerSecond: fps, useLiveVideo: fps > 0)
        }
    }
}
