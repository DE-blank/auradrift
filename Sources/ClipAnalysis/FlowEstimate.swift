import Foundation

/// Dominant motion estimate: a direction vector plus its magnitude.
/// `dx`/`dy` use top-down coordinates (positive `y` points downward), so
/// upward motion yields a negative `dy`.
public struct FlowEstimate: Sendable, Equatable {
    public let dx: Float
    public let dy: Float
    public let magnitude: Float

    /// `magnitude` is derived from the vector components.
    public init(dx: Float, dy: Float) {
        self.dx = dx
        self.dy = dy
        self.magnitude = (dx * dx + dy * dy).squareRoot()
    }

    public static let zero = FlowEstimate(dx: 0, dy: 0)
}
