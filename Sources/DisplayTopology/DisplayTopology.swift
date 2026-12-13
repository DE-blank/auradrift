import Foundation

/// A display enriched with its format and position relative to the main display.
public struct DisplayNode: Sendable, Equatable, Identifiable {
    public let id: DisplayID
    public let descriptor: DisplayDescriptor
    public let format: DisplayFormat
    /// `nil` for the main display.
    public let relativePosition: RelativePosition?

    public init(
        id: DisplayID,
        descriptor: DisplayDescriptor,
        format: DisplayFormat,
        relativePosition: RelativePosition?
    ) {
        self.id = id
        self.descriptor = descriptor
        self.format = format
        self.relativePosition = relativePosition
    }
}

/// A fully resolved display arrangement.
public struct DisplayTopology: Sendable, Equatable {
    public let displays: [DisplayNode]
    public let mainDisplayID: DisplayID

    public init(displays: [DisplayNode], mainDisplayID: DisplayID) {
        self.displays = displays
        self.mainDisplayID = mainDisplayID
    }

    public var mainDisplay: DisplayNode? {
        displays.first { $0.id == mainDisplayID }
    }

    public func display(_ id: DisplayID) -> DisplayNode? {
        displays.first { $0.id == id }
    }
}
