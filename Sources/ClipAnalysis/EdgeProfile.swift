import Foundation

/// Color statistics of a single screen edge band.
public struct EdgeProfile: Sendable, Equatable, Codable {
    public let color: RGBColor
    public let luminance: Float
    public let variance: Float

    public init(color: RGBColor, luminance: Float, variance: Float) {
        self.color = color
        self.luminance = luminance
        self.variance = variance
    }
}

/// Per-edge statistics for all four screen edges.
public struct EdgeProfileSet: Sendable, Equatable, Codable {
    public let top: EdgeProfile
    public let bottom: EdgeProfile
    public let left: EdgeProfile
    public let right: EdgeProfile

    public init(top: EdgeProfile, bottom: EdgeProfile, left: EdgeProfile, right: EdgeProfile) {
        self.top = top
        self.bottom = bottom
        self.left = left
        self.right = right
    }
}
