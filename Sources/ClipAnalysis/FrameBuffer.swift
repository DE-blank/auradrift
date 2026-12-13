import Foundation

/// A raw RGBA frame in top-down row order. Pure data container with no
/// graphics dependencies, so it can be fed with synthetic frames in tests.
public struct FrameBuffer: Sendable, Equatable {
    public let width: Int
    public let height: Int
    /// `width * height * 4` bytes, four `UInt8` per pixel in R, G, B, A order.
    public let rgba: [UInt8]
    /// `true` when the buffer could not be built from the requested dimensions
    /// and was replaced by a defensive 1×1 transparent fallback. Callers should
    /// check this flag (or filter such frames out) before analyzing, since the
    /// fallback carries no meaningful image data.
    public private(set) var isDegenerate: Bool = false

    /// Creates a buffer, validating that the byte array matches the declared
    /// dimensions. On any mismatch (non-positive dimensions or a wrong byte
    /// count) it sets `isDegenerate = true`, falls back to a single transparent
    /// 1×1 pixel rather than trapping or storing an inconsistent state, and —
    /// in debug builds only — logs the mismatch. Callers must rely on
    /// `isDegenerate` to detect the fallback.
    public init(width: Int, height: Int, rgba: [UInt8]) {
        // Bounded dimensions keep `width * height * 4` free of integer overflow.
        let maxDimension = 1 << 14
        let valid = width > 0 && height > 0
            && width <= maxDimension && height <= maxDimension
            && rgba.count == width * height * 4

        if valid {
            self.width = width
            self.height = height
            self.rgba = rgba
            self.isDegenerate = false
        } else {
            self.width = 1
            self.height = 1
            self.rgba = [0, 0, 0, 0]
            self.isDegenerate = true
            // Non-trapping debug visibility: log in debug builds only, so the
            // degenerate-buffer test passes in both debug and release.
            #if DEBUG
            print("[ClipAnalysis] FrameBuffer byte count mismatch — creating degenerate 1×1 frame.")
            #endif
        }
    }

    /// Returns the pixel at the given coordinates as a normalized `RGBColor`.
    /// Coordinates are clamped to the buffer bounds; alpha is ignored.
    public func pixel(_ x: Int, _ y: Int) -> RGBColor {
        let cx = min(max(x, 0), width - 1)
        let cy = min(max(y, 0), height - 1)
        let index = (cy * width + cx) * 4
        let inv: Float = 1.0 / 255.0
        return RGBColor(
            r: Float(rgba[index]) * inv,
            g: Float(rgba[index + 1]) * inv,
            b: Float(rgba[index + 2]) * inv
        )
    }
}
