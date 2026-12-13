import Foundation

/// Pure, headless FPS policy — no AppKit, no timers, no hardware access.
///
/// Maps a `PowerState` and a per-display occlusion flag onto a decision using
/// the priority order from ARCHITECTURE.md §4.4:
/// 1. Screen locked / display asleep → stop the display link.
/// 2. Occluded display → static frame on that display only.
/// 3. Low Power Mode → static frame everywhere.
/// 4. Otherwise → AC 20 FPS / battery 12 FPS.
public enum PowerGuardPolicy {

    /// Returns the target frame rate for a display under the given state and
    /// occlusion flag. A locked screen, low power mode, or occlusion always
    /// yields `0`.
    public static func targetFPS(
        for state: PowerState,
        isOccluded: Bool,
        config: PowerGuardConfig = .default
    ) -> Int {
        decision(for: state, isOccluded: isOccluded, config: config).framesPerSecond
    }

    /// Returns the full decision (frame rate plus the driving reason).
    public static func decision(
        for state: PowerState,
        isOccluded: Bool,
        config: PowerGuardConfig = .default
    ) -> PowerGuardDecision {
        if state.isScreenLocked {
            return PowerGuardDecision(framesPerSecond: 0, reason: .screenInactive)
        }
        if isOccluded {
            return PowerGuardDecision(framesPerSecond: 0, reason: .occluded)
        }
        if state.isLowPowerModeEnabled {
            return PowerGuardDecision(framesPerSecond: 0, reason: .lowPowerMode)
        }
        let fps = state.source == .battery ? config.batteryFPS : config.acFPS
        return PowerGuardDecision(framesPerSecond: fps, reason: .active)
    }
}
