import Foundation

/// Coarse power-source bucket of the Mac.
///
/// Drives the adaptive frame rate: mains power allows the full 20 FPS,
/// battery reduces to a quieter 12 FPS to protect runtime.
public enum PowerSource: String, Sendable, Equatable, CaseIterable {
    case ac
    case battery
}
