import AppKit
import AVFoundation
import Foundation
import ImageIO

/// Asynchronously generates and caches 16:9 thumbnails for video clips and still images.
@MainActor
final class ClipThumbnailCache: ObservableObject {
    @Published private(set) var thumbnails: [URL: NSImage] = [:]
    private var inFlight: Set<URL> = []

    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "tiff", "heic"
    ]

    func thumbnail(for url: URL) -> NSImage? {
        let key = url.standardizedFileURL
        if let cached = thumbnails[key] {
            return cached
        }
        if !inFlight.contains(key) {
            loadThumbnail(for: key)
        }
        return nil
    }

    private func loadThumbnail(for url: URL) {
        inFlight.insert(url)
        let isImage = Self.imageExtensions.contains(url.pathExtension.lowercased())

        Task {
            let image: NSImage?
            if isImage {
                image = Self.makeImageThumbnail(at: url)
            } else {
                image = await Self.makeVideoThumbnail(at: url)
            }

            await MainActor.run {
                self.inFlight.remove(url)
                if let image {
                    self.thumbnails[url] = image
                }
            }
        }
    }

    private static func makeImageThumbnail(at url: URL) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 320,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    private static func makeVideoThumbnail(at url: URL) async -> NSImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 320, height: 180)

        let sampleTime: CMTime
        if let duration = try? await asset.load(.duration),
           duration.isNumeric,
           duration.seconds > 0 {
            let seconds = min(0.5, duration.seconds * 0.2)
            sampleTime = CMTime(seconds: seconds, preferredTimescale: 600)
        } else {
            sampleTime = .zero
        }

        if let (cgImage, _) = try? await generator.image(at: sampleTime) {
            return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        }
        if sampleTime != .zero,
           let (fallbackImage, _) = try? await generator.image(at: .zero) {
            return NSImage(cgImage: fallbackImage, size: NSSize(width: fallbackImage.width, height: fallbackImage.height))
        }
        return nil
    }
}
