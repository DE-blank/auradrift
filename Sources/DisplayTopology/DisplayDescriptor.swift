import Foundation

/// Snapshot of a single display as observed at a point in time.
public struct DisplayDescriptor: Sendable, Equatable, Identifiable {
    public let id: DisplayID
    public let fingerprint: DisplayFingerprint
    /// Top-down bounds in logical points.
    public let bounds: DisplayRect
    public let backingScale: Double
    public let nativeSize: DisplaySize

    public init(
        id: DisplayID,
        fingerprint: DisplayFingerprint,
        bounds: DisplayRect,
        backingScale: Double,
        nativeSize: DisplaySize
    ) {
        self.id = id
        self.fingerprint = fingerprint
        self.bounds = bounds
        self.backingScale = backingScale
        self.nativeSize = nativeSize
    }
}
