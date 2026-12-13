import Foundation

/// Stable identifier for a display within a topology snapshot.
public struct DisplayID: Sendable, Hashable, Comparable, RawRepresentable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public init(_ value: Int) {
        self.rawValue = value
    }

    public static func < (lhs: DisplayID, rhs: DisplayID) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}
