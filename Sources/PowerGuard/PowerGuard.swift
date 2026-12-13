import Foundation

/// State machine that combines the machine-wide `PowerState` with per-display
/// occlusion flags and derives each display's frame rate.
///
/// Occlusion is keyed by the raw display identifier (`CGDirectDisplayID`, i.e.
/// `DisplayID.rawValue`), so this module stays decoupled from `DisplayTopology`
/// and from any AppKit types. Consumers push power-state updates and per-monitor
/// occlusion changes; the machine answers with a `PowerGuardDecision` per display.
public struct PowerGuard: Sendable, Equatable {
    /// FPS tuning. Set once at init, mirroring `ClipAnalyzer.config`.
    public let config: PowerGuardConfig
    /// The current machine-wide power/session state.
    public private(set) var state: PowerState
    /// Raw identifiers of the currently occluded displays.
    public private(set) var occludedDisplayIDs: Set<Int>

    public init(
        config: PowerGuardConfig = .default,
        state: PowerState = PowerState(source: .ac),
        occludedDisplayIDs: Set<Int> = []
    ) {
        self.config = config
        self.state = state
        self.occludedDisplayIDs = occludedDisplayIDs
    }

    /// Replaces the machine-wide power/session state.
    public mutating func updateState(_ state: PowerState) {
        self.state = state
    }

    /// Marks a display as occluded, or clears that marker.
    public mutating func setOccluded(_ occluded: Bool, forDisplay id: Int) {
        if occluded {
            occludedDisplayIDs.insert(id)
        } else {
            occludedDisplayIDs.remove(id)
        }
    }

    /// Replaces the whole occlusion set (e.g. after a topology rebuild).
    public mutating func setOccludedDisplayIDs(_ ids: Set<Int>) {
        occludedDisplayIDs = ids
    }

    /// `true` when the given display is currently marked occluded.
    public func isOccluded(_ id: Int) -> Bool {
        occludedDisplayIDs.contains(id)
    }

    /// The decision for a single display.
    public func decision(forDisplay id: Int) -> PowerGuardDecision {
        PowerGuardPolicy.decision(for: state, isOccluded: isOccluded(id), config: config)
    }

    /// Convenience: just the frame rate for a single display.
    public func targetFPS(forDisplay id: Int) -> Int {
        decision(forDisplay: id).framesPerSecond
    }
}
