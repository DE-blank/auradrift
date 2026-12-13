import Foundation

/// Immutable snapshot of the machine's power and session situation at a point
/// in time, used to derive per-display frame rates without touching hardware.
public struct PowerState: Sendable, Equatable {
    /// Where the machine currently draws its power from.
    public let source: PowerSource
    /// macOS Low Power Mode. When enabled every display shows a static frame.
    public let isLowPowerModeEnabled: Bool
    /// The screen is locked or the display is asleep (session inactive). When
    /// `true` the display link is stopped entirely to reach zero wakeups.
    public let isScreenLocked: Bool

    public init(
        source: PowerSource,
        isLowPowerModeEnabled: Bool = false,
        isScreenLocked: Bool = false
    ) {
        self.source = source
        self.isLowPowerModeEnabled = isLowPowerModeEnabled
        self.isScreenLocked = isScreenLocked
    }
}
