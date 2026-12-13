import CoreGraphics
import Foundation
import simd

/// Computes the ASCII cell grid dimensions and aspect-fit video placement for any viewport aspect ratio.
public struct ASCIIFraming: Equatable, Sendable {
    public let cols: Int
    public let rows: Int
    /// Normalized size (0...1) of the video inside the viewport UV space.
    public let videoScale: SIMD2<Float>
    /// Normalized top-left offset (0...1) of the video inside the viewport UV space.
    public let videoOffset: SIMD2<Float>

    public init(cols: Int, rows: Int, videoScale: SIMD2<Float>, videoOffset: SIMD2<Float>) {
        self.cols = cols
        self.rows = rows
        self.videoScale = videoScale
        self.videoOffset = videoOffset
    }

    public static func compute(
        viewportPoints: CGSize,
        videoSize: CGSize,
        targetCols: Int,
        glyphAspect: Float
    ) -> ASCIIFraming {
        let safeWidth = max(1.0, Double(viewportPoints.width))
        let safeHeight = max(1.0, Double(viewportPoints.height))
        let safeGlyphAspect = max(0.1, Double(glyphAspect))

        let cols = max(16, targetCols)
        let rows = max(8, Int((Double(cols) * safeGlyphAspect * (safeHeight / safeWidth)).rounded()))

        let viewportAspect = safeWidth / safeHeight
        let videoAspect: Double = if videoSize.width > 0, videoSize.height > 0 {
            Double(videoSize.width / videoSize.height)
        } else {
            viewportAspect
        }

        let scaleX: Float
        let scaleY: Float
        if viewportAspect > videoAspect {
            // Wider viewport (e.g. Ultrawide) -> full height, centered horizontally.
            scaleX = Float(videoAspect / viewportAspect)
            scaleY = 1.0
        } else {
            // Taller viewport (e.g. MacBook 16:10 or 9:16 portrait) -> full width, centered vertically.
            scaleX = 1.0
            scaleY = Float(viewportAspect / videoAspect)
        }

        let scale = SIMD2<Float>(scaleX, scaleY)
        let offset = (SIMD2<Float>(1.0, 1.0) - scale) * 0.5

        return ASCIIFraming(cols: cols, rows: rows, videoScale: scale, videoOffset: offset)
    }

    /// Computes the column count for `targetWidth` (in logical points) that preserves
    /// the same logical character width as `referenceCols` on `referenceWidth`.
    public static func columnsForConsistentCellSize(
        referenceWidth: CGFloat,
        referenceCols: Int,
        targetWidth: CGFloat
    ) -> Int {
        let safeRefWidth = max(1.0, Double(referenceWidth))
        let safeTargetWidth = max(1.0, Double(targetWidth))
        let safeRefCols = max(16, referenceCols)
        let cellWidthPt = safeRefWidth / Double(safeRefCols)
        return max(16, Int((safeTargetWidth / cellWidthPt).rounded()))
    }
}
