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

    private let device: MTLDevice
    private let sourceURL: URL
    private let isStaticImage: Bool

    private var queuePlayer: AVQueuePlayer?
    private var playerLooper: AVPlayerLooper?
    private var outputsByItem: [ObjectIdentifier: AVPlayerItemVideoOutput] = [:]
    private var textureCache: CVMetalTextureCache?

    private var staticTexture: MTLTexture?
    private var activeCVTexture: CVMetalTexture?
    private var activeMTLTexture: MTLTexture?
    private var frameCounter: UInt64 = 0

    private var videoDuration: Double = 0
    private var openingTextures: [MTLTexture] = []
    private var isLoadingOpeningFrames: Bool = false

    /// Read-only access to the latest available texture for secondary Mirror-Warp renderers.
    public var cachedTexture: MTLTexture? {
        staticTexture ?? activeMTLTexture
    }

    /// Enables smooth crossfade blending near the end of a looping video clip.
    public var crossfadeEnabled: Bool = false {
        didSet {
            if crossfadeEnabled {
                preloadOpeningFramesIfNeeded()
            }
        }
    }

    public init(url: URL, device: MTLDevice, crossfadeEnabled: Bool = false) throws {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw RendererError.clipLoadFailed("File does not exist at \(url.path)")
        }

        let ext = url.pathExtension.lowercased()
        let isImage = ["png", "jpg", "jpeg", "webp", "tiff", "heic"].contains(ext)
        self.device = device
        self.sourceURL = url
        self.isStaticImage = isImage
        self.crossfadeEnabled = crossfadeEnabled

        if isImage {
            try loadStaticImage(url: url, device: device)
        } else {
            try loadVideoLoop(url: url, device: device)
            if crossfadeEnabled {
                preloadOpeningFramesIfNeeded()
            }
        }
    }

    /// Returns the opening-frame texture and blend alpha `[0, 1]` when crossfading near loop end.
    public func crossfadeState() -> (texture: MTLTexture?, alpha: Float) {
        guard crossfadeEnabled,
              !isStaticImage,
              !openingTextures.isEmpty,
              videoDuration > 0,
              let currentSeconds = queuePlayer?.currentTime().seconds,
              currentSeconds.isFinite else {
            return (nil, 0)
        }
        let sample = CrossfadeTiming.sample(
            currentTime: currentSeconds,
            duration: videoDuration,
            crossfadeDuration: 0.75,
            frameCount: openingTextures.count
        )
        guard sample.alpha > 0.001 else {
            return (nil, 0)
        }
        return (openingTextures[sample.frameIndex], sample.alpha)
    }

    private func preloadOpeningFramesIfNeeded() {
        guard !isStaticImage, openingTextures.isEmpty, !isLoadingOpeningFrames else {
            return
        }
        isLoadingOpeningFrames = true
        let assetURL = sourceURL
        let mtlDevice = device

        Task { [weak self] in
            let asset = AVURLAsset(url: assetURL)
            guard let durationTime = try? await asset.load(.duration),
                  durationTime.isNumeric else {
                await MainActor.run { [weak self] in
                    self?.isLoadingOpeningFrames = false
                }
                return
            }

            let durationSeconds = durationTime.seconds
            let crossfadeDuration = 0.75
            guard durationSeconds >= crossfadeDuration * 2.5 else {
                await MainActor.run { [weak self] in
                    self?.videoDuration = durationSeconds
                    self?.isLoadingOpeningFrames = false
                }
                return
            }

            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 640, height: 360)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero

            let frameCount = 10
            let loader = MTKTextureLoader(device: mtlDevice)
            let loaderOptions: [MTKTextureLoader.Option: Any] = [
                .SRGB: false,
                .origin: MTKTextureLoader.Origin.topLeft
            ]

            var extracted: [MTLTexture] = []
            extracted.reserveCapacity(frameCount)

            for idx in 0..<frameCount {
                let t = crossfadeDuration * Double(idx) / Double(max(1, frameCount - 1))
                let cmTime = CMTime(seconds: t, preferredTimescale: 600)
                if let (cgImage, _) = try? await generator.image(at: cmTime),
                   let tex = try? await loader.newTexture(cgImage: cgImage, options: loaderOptions) {
                    extracted.append(tex)
                }
            }

            let texturesSnapshot = extracted
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.videoDuration = durationSeconds
                self.openingTextures = texturesSnapshot
                self.isLoadingOpeningFrames = false
            }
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
