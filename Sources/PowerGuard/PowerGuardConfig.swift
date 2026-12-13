import Foundation

/// Tuning knobs for the `PowerGuard` FPS policy. All values are sanitized to
/// non-negative ranges so a bad configuration degrades to a static frame
/// instead of an invalid display link range.
public struct PowerGuardConfig: Sendable, Equatable {
    /// Frame rate on mains power with a visible display.
    public var acFPS: Int
    /// Frame rate on battery with a visible display.
    public var batteryFPS: Int

    public init(acFPS: Int = 20, batteryFPS: Int = 12) {
        self.acFPS = max(acFPS, 0)
        self.batteryFPS = max(batteryFPS, 0)
    }

    public static let `default` = PowerGuardConfig()
}
