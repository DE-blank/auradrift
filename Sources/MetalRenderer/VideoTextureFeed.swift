import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import Metal
import MetalKit

/// Errors thrown by the Metal ASCII renderer pipeline.
public enum RendererError: Error, CustomStringConvertible {
    case metalUnavailable
    case commandQueueUnavailable
    case shaderResourceMissing
    case shaderCompileFailed(String)
    case glyphAtlasCreationFailed(String)
    case clipLoadFailed(String)

    public var description: String {
        switch self {
        case .metalUnavailable:
            return "Metal device unavailable on this Mac."
        case .commandQueueUnavailable:
            return "Could not create MTLCommandQueue."
        case .shaderResourceMissing:
            return "ASCIIShader.metal resource not found in MetalRenderer bundle."
        case .shaderCompileFailed(let msg):
            return "Metal shader compilation failed: \(msg)"
        case .glyphAtlasCreationFailed(let msg):
            return "GlyphAtlas creation failed: \(msg)"
        case .clipLoadFailed(let msg):
            return "Clip loading failed: \(msg)"
        }
    }
}

/// Supplies Metal textures from either a seamlessly looping `.mp4`/`.mov` via AVFoundation
/// (hardware-decoded, Zero-Copy `CVMetalTextureCache`) or a static `.png`/`.jpg` image.
public final class VideoTextureFeed {
    public private(set) var videoSize: CGSize = CGSize(width: 16, height: 9)

    private var queuePlayer: AVQueuePlayer?
    private var playerLooper: AVPlayerLooper?
    private var outputsByItem: [ObjectIdentifier: AVPlayerItemVideoOutput] = [:]
    private var textureCache: CVMetalTextureCache?

    private var staticTexture: MTLTexture?
    private var activeCVTexture: CVMetalTexture?
    private var activeMTLTexture: MTLTexture?
    private var frameCounter: UInt64 = 0

    public init(url: URL, device: MTLDevice) throws {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw RendererError.clipLoadFailed("File does not exist at \(url.path)")
        }

        let ext = url.pathExtension.lowercased()
        if ["png", "jpg", "jpeg", "webp", "tiff", "heic"].contains(ext) {
            try loadStaticImage(url: url, device: device)
        } else {
            try loadVideoLoop(url: url, device: device)
        }
    }

    public func play() {
        queuePlayer?.play()
    }

    public func pause() {
        queuePlayer?.pause()
    }

    /// Returns the latest `MTLTexture` (either newly decoded video frame or last cached frame / static image).
    public func currentTexture() -> MTLTexture? {
        if let staticTexture {
            return staticTexture
        }

        guard let queuePlayer, let textureCache, let currentItem = queuePlayer.currentItem else {
            return activeMTLTexture
        }

        let itemID = ObjectIdentifier(currentItem)
        let videoOutput: AVPlayerItemVideoOutput
        if let existing = outputsByItem[itemID] {
            videoOutput = existing
        } else {
            let created = Self.makeVideoOutput()
            currentItem.add(created)
            outputsByItem[itemID] = created
            updateVideoSize(from: currentItem)
            videoOutput = created
        }

        let hostTime = CACurrentMediaTime()
        let itemTime = videoOutput.itemTime(forHostTime: hostTime)
        guard itemTime.isValid, videoOutput.hasNewPixelBuffer(forItemTime: itemTime) else {
            return activeMTLTexture
        }

        guard let pixelBuffer = videoOutput.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: nil) else {
            return activeMTLTexture
        }

        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        if width > 0, height > 0 {
            videoSize = CGSize(width: width, height: height)
        }

        var cvTextureOut: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            textureCache,
            pixelBuffer,
            nil,
            .bgra8Unorm,
            width,
            height,
            0,
            &cvTextureOut
        )

        guard status == kCVReturnSuccess,
              let cvTexture = cvTextureOut,
              let mtlTexture = CVMetalTextureGetTexture(cvTexture) else {
            return activeMTLTexture
        }

        // Retain `CVMetalTexture` strongly so backing memory stays valid for this frame.
        activeCVTexture = cvTexture
        activeMTLTexture = mtlTexture

        frameCounter &+= 1
        if frameCounter % 120 == 0 {
            CVMetalTextureCacheFlush(textureCache, 0)
        }

        return mtlTexture
    }

    private func loadStaticImage(url: URL, device: MTLDevice) throws {
        let loader = MTKTextureLoader(device: device)
        let options: [MTKTextureLoader.Option: Any] = [
            .SRGB: false,
            .origin: MTKTextureLoader.Origin.topLeft
        ]
        let texture = try loader.newTexture(URL: url, options: options)
        self.staticTexture = texture
        self.videoSize = CGSize(width: texture.width, height: texture.height)
    }

    private func loadVideoLoop(url: URL, device: MTLDevice) throws {
        var cacheOut: CVMetalTextureCache?
        let cacheStatus = CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cacheOut)
        guard cacheStatus == kCVReturnSuccess, let cache = cacheOut else {
            throw RendererError.clipLoadFailed("Could not create CVMetalTextureCache (status \(cacheStatus))")
        }
        self.textureCache = cache

        let asset = AVURLAsset(url: url)
        let templateItem = AVPlayerItem(asset: asset)

        let player = AVQueuePlayer()
        player.isMuted = true
        player.actionAtItemEnd = .none
        player.automaticallyWaitsToMinimizeStalling = false
        let looper = AVPlayerLooper(player: player, templateItem: templateItem)

        for item in looper.loopingPlayerItems {
            let output = Self.makeVideoOutput()
            item.add(output)
            outputsByItem[ObjectIdentifier(item)] = output
        }

        if let firstItem = player.currentItem {
            if outputsByItem[ObjectIdentifier(firstItem)] == nil {
                let output = Self.makeVideoOutput()
                firstItem.add(output)
                outputsByItem[ObjectIdentifier(firstItem)] = output
            }
            updateVideoSize(from: firstItem)
        }

        self.queuePlayer = player
        self.playerLooper = looper
    }

    private static func makeVideoOutput() -> AVPlayerItemVideoOutput {
        let pixelAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: pixelAttributes)
        output.suppressesPlayerRendering = true
        return output
    }

    private func updateVideoSize(from item: AVPlayerItem) {
        let size = item.presentationSize
        if size.width > 0, size.height > 0 {
            videoSize = size
            return
        }
        let asset = item.asset
        Task { [weak self] in
            guard let tracks = try? await asset.loadTracks(withMediaType: .video),
                  let track = tracks.first,
                  let naturalSize = try? await track.load(.naturalSize),
                  let preferredTransform = try? await track.load(.preferredTransform) else {
                return
            }
            let transformed = naturalSize.applying(preferredTransform)
            let absSize = CGSize(width: abs(transformed.width), height: abs(transformed.height))
            if absSize.width > 0, absSize.height > 0 {
                await MainActor.run { [weak self] in
                    self?.videoSize = absSize
                }
            }
        }
    }

    deinit {
        queuePlayer?.pause()
        playerLooper?.disableLooping()
        if let textureCache {
            CVMetalTextureCacheFlush(textureCache, 0)
        }
    }
}
