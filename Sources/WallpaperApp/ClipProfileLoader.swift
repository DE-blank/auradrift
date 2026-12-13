import AVFoundation
import CoreGraphics
import Foundation
import ImageIO

import ClipAnalysis

/// Extracts an `AmbientProfile` from a clip exactly once at load time.
///
/// The analysis is deliberately a one-shot: it runs only when the app loads a
/// clip and never re-samples during playback, so it cannot compete with the
/// render loop for CPU. Any failure (missing file, undecodable image, video
/// frame extraction error) returns `nil`, which the caller passes through and
/// the renderer treats as `AmbientProfile.neutral`.
enum ClipProfileLoader {

    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "tiff", "heic",
    ]

    /// Returns a profile for a still image or a video, or `nil` on any failure.
    static func loadProfile(from url: URL) async -> AmbientProfile? {
        let ext = url.pathExtension.lowercased()
        if imageExtensions.contains(ext) {
            return profileFromImage(at: url)
        }
        return await profileFromVideo(at: url)
    }

    // MARK: - Still images

    private static func profileFromImage(at url: URL) -> AmbientProfile? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }

        // Decode a bounded thumbnail (with EXIF orientation applied) instead of
        // the full-resolution image, so an 8K still can't balloon the heap.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 256,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]

        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let frame = frameBuffer(from: image) else {
            return nil
        }
        return ClipAnalyzer().analyzeSingle(frame)
    }

    // MARK: - Video

    private static func profileFromVideo(at url: URL) async -> AmbientProfile? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 160, height: 160)
        // Deterministic sampling: exact frame times, no tolerance-based seeking.
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero

        let duration: CMTime
        do {
            duration = try await asset.load(.duration)
        } catch {
            return nil
        }
        guard duration.isNumeric, duration.seconds > 0 else { return nil }

        let sampleCount = 5
        var frames: [FrameBuffer] = []
        frames.reserveCapacity(sampleCount)

        for index in 0..<sampleCount {
            let time = CMTimeMultiplyByFloat64(duration, multiplier: Float64(index) / Float64(sampleCount))
            do {
                let (cgImage, _) = try await generator.image(at: time)
                if let frame = frameBuffer(from: cgImage) {
                    frames.append(frame)
                }
            } catch {
                // A single failed frame must not abort the whole profile; the
                // remaining evenly-spaced samples still carry useful signal.
                continue
            }
        }

        guard !frames.isEmpty else { return nil }
        return ClipAnalyzer().analyze(frames: frames)
    }

    // MARK: - CGImage → FrameBuffer

    /// Renders a `CGImage` into a top-down RGBA `FrameBuffer`.
    ///
    /// No vertical flip is required: `CGContext.draw(_:in:)` draws the image
    /// upright, and a fresh `CGBitmapContext` writes row 0 of the data buffer
    /// as the top of the image — already matching `FrameBuffer`'s top-down
    /// convention, so edge bands and the flow direction are not inverted.
    private static func frameBuffer(from image: CGImage) -> FrameBuffer? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }

        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

        let success: Bool = pixels.withUnsafeMutableBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return false }
            guard let context = CGContext(
                data: baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) else {
                return false
            }

            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }

        guard success else { return nil }
        return FrameBuffer(width: width, height: height, rgba: pixels)
    }
}
