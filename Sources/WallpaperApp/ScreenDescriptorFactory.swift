import AppKit
import CoreGraphics
import Foundation

import DisplayTopology

/// Bridges AppKit's `NSScreen` list into the platform-neutral `DisplayTopology`
/// types, converting macOS's bottom-left-origin coordinates into the top-down
/// convention used everywhere else in the app.
///
/// `NSScreen` is `@MainActor`-isolated in modern SDKs, so this factory is
/// `@MainActor` too: it is only ever called from the app's main-actor context.
/// Screens without a resolvable `NSScreenNumber` (or with a degenerate frame)
/// are skipped rather than collapsed onto a shared placeholder `DisplayID`.
@MainActor
enum ScreenDescriptorFactory {

    /// Builds one `DisplayDescriptor` per usable `NSScreen`, using the display's
    /// `NSScreenNumber` as its `CGDirectDisplayID` and `DisplayID`.
    ///
    /// The top-down `y` is derived from the union of the *valid* frames: the
    /// highest screen sits at `y = 0`, so positions match the top-down layout
    /// the topology engine and renderers expect.
    static func descriptors(from screens: [NSScreen]) -> [DisplayDescriptor] {
        // Only screens with a resolvable display ID and a non-degenerate frame
        // participate; the rest are skipped.
        let validScreens = screens.filter { screen in
            guard cgDisplayID(of: screen) != nil else { return false }
            return screen.frame.width > 0 && screen.frame.height > 0
        }

        let unionMaxY: CGFloat = validScreens.map { $0.frame.maxY }.max() ?? 0

        return validScreens.compactMap { screen in
            guard let displayID = cgDisplayID(of: screen) else { return nil }
            let frame = screen.frame
            let topDownY = unionMaxY - frame.maxY
            let nativeSize = nativeSize(of: screen, displayID: displayID)

            let rawVendor = CGDisplayVendorNumber(displayID)
            let rawModel = CGDisplayModelNumber(displayID)
            let rawSerial = CGDisplaySerialNumber(displayID)

            // CoreGraphics returns 0 when a field is unavailable (e.g. virtual
            // or built-in displays without a reported serial number); map 0 to nil.
            let fingerprint = DisplayFingerprint(
                vendorID: rawVendor == 0 ? nil : rawVendor,
                productID: rawModel == 0 ? nil : rawModel,
                serialNumber: rawSerial == 0 ? nil : rawSerial,
                name: screen.localizedName,
                nativeSize: nativeSize
            )

            return DisplayDescriptor(
                id: DisplayID(Int(displayID)),
                fingerprint: fingerprint,
                bounds: DisplayRect(
                    x: Double(frame.minX),
                    y: Double(topDownY),
                    width: Double(frame.width),
                    height: Double(frame.height)
                ),
                backingScale: Double(screen.backingScaleFactor),
                nativeSize: nativeSize
            )
        }
    }

    /// Maps each screen's `DisplayID` to its backing `NSScreen`, so the
    /// renderer can resolve a topology node back to an AppKit window target.
    static func screenMap(from screens: [NSScreen]) -> [DisplayID: NSScreen] {
        var map: [DisplayID: NSScreen] = [:]
        map.reserveCapacity(screens.count)
        for screen in screens {
            guard let displayID = cgDisplayID(of: screen) else { continue }
            map[DisplayID(Int(displayID))] = screen
        }
        return map
    }

    // MARK: - Helpers

    private static func cgDisplayID(of screen: NSScreen) -> CGDirectDisplayID? {
        guard let value = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        return CGDirectDisplayID(value.uint32Value)
    }

    private static func nativeSize(of screen: NSScreen, displayID: CGDirectDisplayID) -> DisplaySize {
        let pixelWidth = CGDisplayPixelsWide(displayID)
        let pixelHeight = CGDisplayPixelsHigh(displayID)
        if pixelWidth > 0, pixelHeight > 0 {
            return DisplaySize(width: Double(pixelWidth), height: Double(pixelHeight))
        }

        // Fallback for displays whose native pixel size is unreported: derive a
        // best-effort size from the logical frame and backing scale.
        let frame = screen.frame
        let scale = screen.backingScaleFactor
        return DisplaySize(
            width: Double((frame.width * scale).rounded()),
            height: Double((frame.height * scale).rounded())
        )
    }
}
