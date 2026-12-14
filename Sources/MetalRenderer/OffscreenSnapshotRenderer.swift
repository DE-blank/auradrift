import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Metal
import MetalKit
import UniformTypeIdentifiers

public enum OffscreenSnapshotError: Error, CustomStringConvertible {
    case textureCreationFailed
    case commandBufferFailed
    case pngEncodingFailed

    public var description: String {
        switch self {
        case .textureCreationFailed:
            return "Could not create offscreen render target texture."
        case .commandBufferFailed:
            return "Could not encode or execute offscreen Metal snapshot."
        case .pngEncodingFailed:
            return "Could not encode offscreen snapshot texture to PNG."
        }
    }
}

/// Renders single ASCII or Ambient Metal frames into offscreen PNG snapshots,
/// used for static system wallpaper syncing and battery/Low-Power lock-screen fallbacks.
@MainActor
public final class OffscreenSnapshotRenderer {
    public let context: MetalContext

    public init(context: MetalContext) {
        self.context = context
    }

    /// Renders a single frame at the requested pixel dimensions and writes a PNG atomically to `outputURL`.
    public func renderPNG(
        pixelWidth: Int,
        pixelHeight: Int,
        params: ASCIIFrameRenderParams,
        to outputURL: URL
    ) throws {
        let width = min(max(pixelWidth, 1), 8192)
        let height = min(max(pixelHeight, 1), 8192)

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared

        guard let texture = context.device.makeTexture(descriptor: descriptor) else {
            throw OffscreenSnapshotError.textureCreationFailed
        }

        guard let commandBuffer = context.commandQueue.makeCommandBuffer(),
              ASCIIFrameEncoder.encode(
                  context: context,
                  commandBuffer: commandBuffer,
                  targetTexture: texture,
                  params: params
              ) else {
            throw OffscreenSnapshotError.commandBufferFailed
        }

        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()

        if commandBuffer.error != nil {
            throw OffscreenSnapshotError.commandBufferFailed
        }

        let bytesPerRow = width * 4
        var buffer = Data(count: bytesPerRow * height)
        buffer.withUnsafeMutableBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return }
            texture.getBytes(
                baseAddress,
                bytesPerRow: bytesPerRow,
                from: MTLRegionMake2D(0, 0, width, height),
                mipmapLevel: 0
            )
        }

        guard let provider = CGDataProvider(data: buffer as CFData),
              let cgImage = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: bytesPerRow,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: false,
                  intent: .defaultIntent
              ) else {
            throw OffscreenSnapshotError.pngEncodingFailed
        }

        let directory = outputURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let tempURL = directory.appendingPathComponent(".\(outputURL.lastPathComponent).tmp-\(UUID().uuidString)")
        guard let destination = CGImageDestinationCreateWithURL(tempURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw OffscreenSnapshotError.pngEncodingFailed
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: tempURL)
            throw OffscreenSnapshotError.pngEncodingFailed
        }

        let fm = FileManager.default
        if fm.fileExists(atPath: outputURL.path) {
            _ = try fm.replaceItemAt(outputURL, withItemAt: tempURL)
        } else {
            try fm.moveItem(at: tempURL, to: outputURL)
        }
        try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: outputURL.path)
    }

    /// Loads a representative texture for an image or video clip synchronously when no live
    /// `VideoTextureFeed.cachedTexture` is available yet (for example on launch or in a static saver).
    public func loadSnapshotTexture(from clipURL: URL) -> (texture: MTLTexture, size: CGSize)? {
        guard FileManager.default.fileExists(atPath: clipURL.path) else { return nil }
        let ext = clipURL.pathExtension.lowercased()
        let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "webp", "tiff", "heic"]
        let loader = MTKTextureLoader(device: context.device)
        let options: [MTKTextureLoader.Option: Any] = [
            .SRGB: false,
            .origin: MTKTextureLoader.Origin.topLeft
        ]

        if imageExtensions.contains(ext) {
            guard let texture = try? loader.newTexture(URL: clipURL, options: options) else {
                return nil
            }
            return (texture, CGSize(width: texture.width, height: texture.height))
        }

        let asset = AVURLAsset(url: clipURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1920, height: 1080)

        let candidateTimes = [
            CMTime(seconds: 0.5, preferredTimescale: 600),
            .zero
        ]
        for time in candidateTimes {
            var actualTime = CMTime.zero
            if let cgImage = try? generator.copyCGImage(at: time, actualTime: &actualTime),
               let texture = try? loader.newTexture(cgImage: cgImage, options: options) {
                return (texture, CGSize(width: texture.width, height: texture.height))
            }
        }
        return nil
    }
}
