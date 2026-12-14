import Foundation

/// Direction of a display relative to the main display.
public enum NeighborDirection: String, Sendable, Equatable, CaseIterable, Codable {
    case left
    case right
    case above
    case below
}

/// Geometric relationship of a non-main display to the main display.
public struct RelativePosition: Sendable, Equatable {
    public let direction: NeighborDirection
    /// Overlap length with the adjacent main-display edge (0 when only touching
    /// at a corner or fully diagonal).
    public let sharedEdgeLength: Double
    /// Signed shift of the neighbor's edge center along the main edge.
    /// Positive means down (for left/right) or right (for above/below).
    public let offset: Double

    public init(direction: NeighborDirection, sharedEdgeLength: Double, offset: Double) {
        self.direction = direction
        self.sharedEdgeLength = sharedEdgeLength
        self.offset = offset
    }
}
