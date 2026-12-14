import AppKit
import CoreGraphics
import Foundation

/// Resolves stable display UUID strings for `NSScreen` and `CGDirectDisplayID`
/// so display roles and snapshots match across `Auradrift.app` and `Auradrift.saver`.
public enum DisplayUUID {
    public static func uuidString(for displayID: CGDirectDisplayID) -> String {
        if let cfUUID = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue(),
           let string = CFUUIDCreateString(nil, cfUUID) as String? {
            return string
        }
        return String(displayID)
    }

    @MainActor
    public static func uuidString(for screen: NSScreen) -> String? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        return uuidString(for: CGDirectDisplayID(number.uint32Value))
    }
}
