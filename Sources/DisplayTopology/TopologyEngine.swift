import Foundation

/// Pure, headless computation of a display topology from raw descriptors.
public enum TopologyEngine {

    /// Clockwise ordering used to sort non-main displays around the main one.
    private static let directionOrder: [NeighborDirection: Int] = [
        .right: 0, .below: 1, .left: 2, .above: 3,
    ]

    /// Sentinel value used for `mainDisplayID` when `descriptors` is empty and
    /// no main display can be resolved. A negative raw value can never collide
    /// with a real display identifier.
    private static let emptyMainDisplayID = DisplayID(-1)

    /// Builds a topology, resolving the main display and the relative position
    /// of every other display against it.
    public static func compute(
        descriptors: [DisplayDescriptor],
        mainOverride: DisplayID? = nil,
        primaryID: DisplayID? = nil
    ) -> DisplayTopology {
        guard let mainID = resolveMainID(
            descriptors: descriptors,
            mainOverride: mainOverride,
            primaryID: primaryID
        ) else {
            return DisplayTopology(displays: [], mainDisplayID: emptyMainDisplayID)
        }
        guard let mainDescriptor = descriptors.first(where: { $0.id == mainID }) else {
            return DisplayTopology(displays: [], mainDisplayID: mainID)
        }

        let mainBounds = mainDescriptor.bounds
        let mainNode = DisplayNode(
            id: mainID,
            descriptor: mainDescriptor,
            format: DisplayFormat(aspectRatio: mainDescriptor.nativeSize.aspectRatio),
            relativePosition: nil
        )

        let others = descriptors
            .filter { $0.id != mainID }
            .map { descriptor -> DisplayNode in
                DisplayNode(
                    id: descriptor.id,
                    descriptor: descriptor,
                    format: DisplayFormat(aspectRatio: descriptor.nativeSize.aspectRatio),
                    relativePosition: relativePosition(of: descriptor.bounds, relativeTo: mainBounds)
                )
            }
            .sorted { lhs, rhs in
                let leftRank = directionOrder[lhs.relativePosition?.direction ?? .right] ?? 0
                let rightRank = directionOrder[rhs.relativePosition?.direction ?? .right] ?? 0
                if leftRank != rightRank { return leftRank < rightRank }
                return lhs.id < rhs.id
            }

        return DisplayTopology(displays: [mainNode] + others, mainDisplayID: mainID)
    }

    // MARK: - Main display resolution

    private static func resolveMainID(
        descriptors: [DisplayDescriptor],
        mainOverride: DisplayID?,
        primaryID: DisplayID?
    ) -> DisplayID? {
        let ids = Set(descriptors.map { $0.id })
        if let mainOverride, ids.contains(mainOverride) {
            return mainOverride
        }
        if let primaryID, ids.contains(primaryID) {
            return primaryID
        }
        return descriptors
            .max { lhs, rhs in
                let lhsArea = lhs.bounds.width * lhs.bounds.height
                let rhsArea = rhs.bounds.width * rhs.bounds.height
                if lhsArea != rhsArea { return lhsArea < rhsArea }
                // Deterministic tie-break: on equal area the smaller raw id wins.
                return lhs.id.rawValue > rhs.id.rawValue
            }?
            .id
    }

    // MARK: - Relative geometry

    private static func relativePosition(of n: DisplayRect, relativeTo m: DisplayRect) -> RelativePosition {
        // Determine the direction primarily from edge proximity (the gap along
        // each axis), not just the center delta. A neighbor is cleanly on one
        // side when its far edge does not cross the main display's near edge.
        let gapLeft = m.minX - n.maxX
        let gapRight = n.minX - m.maxX
        let gapTop = m.minY - n.maxY
        let gapBottom = n.minY - m.maxY

        let horizontalEdge: NeighborDirection? =
            gapLeft >= 0 ? .left : (gapRight >= 0 ? .right : nil)
        let verticalEdge: NeighborDirection? =
            gapTop >= 0 ? .above : (gapBottom >= 0 ? .below : nil)

        switch (horizontalEdge, verticalEdge) {
        case (.some(let direction), .none):
            // Clean horizontal neighbor: shared edge is measured on the
            // vertical axis, offset is the vertical center shift.
            return RelativePosition(
                direction: direction,
                sharedEdgeLength: verticalOverlap(n, m),
                offset: n.centerY - m.centerY
            )
        case (.none, .some(let direction)):
            // Clean vertical neighbor: shared edge is measured on the
            // horizontal axis, offset is the horizontal center shift.
            return RelativePosition(
                direction: direction,
                sharedEdgeLength: horizontalOverlap(n, m),
                offset: n.centerX - m.centerX
            )
        default:
            // Ambiguous (diagonal) or overlapping: there is no shared edge, so
            // fall back to the dominant center delta for the direction.
            let dx = n.centerX - m.centerX
            let dy = n.centerY - m.centerY
            if abs(dx) >= abs(dy) {
                return RelativePosition(
                    direction: dx < 0 ? .left : .right,
                    sharedEdgeLength: 0,
                    offset: dy
                )
            } else {
                return RelativePosition(
                    direction: dy < 0 ? .above : .below,
                    sharedEdgeLength: 0,
                    offset: dx
                )
            }
        }
    }

    /// Length of the intersection of `n` and `m` when projected onto the Y axis.
    private static func verticalOverlap(_ n: DisplayRect, _ m: DisplayRect) -> Double {
        max(0, min(n.maxY, m.maxY) - max(n.minY, m.minY))
    }

    /// Length of the intersection of `n` and `m` when projected onto the X axis.
    private static func horizontalOverlap(_ n: DisplayRect, _ m: DisplayRect) -> Double {
        max(0, min(n.maxX, m.maxX) - max(n.minX, m.minX))
    }
}
