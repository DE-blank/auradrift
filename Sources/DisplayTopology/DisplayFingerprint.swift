import Foundation

/// Minimal hardware identity of a display, used to recognize recurring setups.
public struct DisplayFingerprint: Sendable, Hashable {
    public let vendorID: UInt32?
    public let productID: UInt32?
    public let serialNumber: UInt32?
    public let name: String
    public let nativeSize: DisplaySize

    public init(
        vendorID: UInt32? = nil,
        productID: UInt32? = nil,
        serialNumber: UInt32? = nil,
        name: String,
        nativeSize: DisplaySize
    ) {
        self.vendorID = vendorID
        self.productID = productID
        self.serialNumber = serialNumber
        self.name = name
        self.nativeSize = nativeSize
    }

    /// Deterministic key identifying the display across sessions.
    ///
    /// EDID fields are preferred when available, but `name` and `nativeSize`
    /// are *always* appended so that two physically identical monitors (same
    /// or missing EDID) do not collapse onto the same key.
    public var stableKey: String {
        var parts: [String] = []
        if let vendorID { parts.append("v=\(vendorID)") }
        if let productID { parts.append("p=\(productID)") }
        if let serialNumber { parts.append("s=\(serialNumber)") }
        parts.append("n=\(name)")
        parts.append("d=\(Int(nativeSize.width))x\(Int(nativeSize.height))")
        return parts.joined(separator: "|")
    }
}
