import Foundation

import ClipAnalysis
import DisplayTopology

/// Pure routing logic mapping a neighbor's direction (relative to the main
/// display) onto the ambient monitor's facing edge and the inherited edge
/// profile. Kept free of AppKit/Metal so it stays headless-testable.
public enum AmbientEdgeRouting {
    /// The edge of the *ambient* monitor that faces the main monitor. The raw
    /// values are consumed verbatim by the ambient shader's `edgeDirection`.
    public enum FacingEdge: UInt32, Sendable, Equatable {
        case top = 0
        case bottom = 1
        case left = 2
        case right = 3
        case none = 4
    }

    /// The edge of the AMBIENT monitor that points toward the main monitor.
    public static func facingEdge(for direction: NeighborDirection) -> FacingEdge {
        switch direction {
        case .left:
            return .right
        case .right:
            return .left
        case .above:
            return .bottom
        case .below:
            return .top
        }
    }

    /// The edge profile inherited from the main monitor for the given neighbor
    /// direction.
    public static func edgeProfile(for direction: NeighborDirection, in profile: AmbientProfile) -> EdgeProfile {
        switch direction {
        case .left:
            return profile.edges.left
        case .right:
            return profile.edges.right
        case .above:
            return profile.edges.top
        case .below:
            return profile.edges.bottom
        }
    }
}
