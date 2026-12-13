import Foundation

/// Width/height pair in points. Platform-neutral geometry value type
/// (no CoreGraphics dependency) so the module stays headless-testable.
public struct DisplaySize: Sendable, Equatable, Hashable {
    public let width: Double
    public let height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    public var aspectRatio: Double {
        height != 0 ? width / height : 0
    }
}

/// Axis-aligned rectangle in top-down screen coordinates (y grows downward).
public struct DisplayRect: Sendable, Equatable, Hashable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var minX: Double { x }
    public var maxX: Double { x + width }
    public var minY: Double { y }
    public var maxY: Double { y + height }
    public var centerX: Double { x + width / 2 }
    public var centerY: Double { y + height / 2 }

    public var size: DisplaySize { DisplaySize(width: width, height: height) }
}
