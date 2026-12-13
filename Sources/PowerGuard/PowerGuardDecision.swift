import Foundation

/// Why a display renders at its current frame rate (or not at all).
public enum PowerGuardReason: String, Sendable, Equatable, CaseIterable {
    /// Rendering normally at the source-dependent frame rate.
    case active
    /// macOS Low Power Mode is on: show a static frame everywhere.
    case lowPowerMode
    /// This display is occluded (e.g. a fullscreen app): static frame on this
    /// display only.
    case occluded
    /// Screen locked or display asleep: the display link should be stopped.
    case screenInactive
}

/// The per-display outcome of the power policy.
public struct PowerGuardDecision: Sendable, Equatable {
    /// Target frames per second for this display. Always `0` for every reason
    /// other than `.active`.
    public let framesPerSecond: Int
    /// The dominant condition that produced this decision.
    public let reason: PowerGuardReason

    public init(framesPerSecond: Int, reason: PowerGuardReason) {
        self.framesPerSecond = framesPerSecond
        self.reason = reason
    }

    /// `true` when the display keeps its last frame but stops updating.
    public var isStaticFrame: Bool {
        reason == .lowPowerMode || reason == .occluded
    }

    /// `true` when the display link should be stopped entirely (zero wakeups).
    public var shouldStopDisplayLink: Bool {
        reason == .screenInactive
    }
}
