import AppKit
import Foundation
import Metal
import QuartzCore
import simd

/// Byte-aligned uniform buffer matching `ASCIIUniforms` in `ASCIIShader.metal`.
public struct ASCIIUniforms {
    public var viewportSize: SIMD2<Float>
    public var gridSize: SIMD2<Float>
    public var videoScale: SIMD2<Float>
    public var videoOffset: SIMD2<Float>
    public var glyphCount: UInt32
    public var densityCount: UInt32
    public var hasVideo: UInt32
    public var edgeThreshold: Float
    public var contrastBoost: Float
    public var time: Float
    public var _padding: SIMD2<Float> = .zero

    public init(
        viewportSize: SIMD2<Float>,
        gridSize: SIMD2<Float>,
        videoScale: SIMD2<Float>,
        videoOffset: SIMD2<Float>,
        glyphCount: UInt32,
        densityCount: UInt32,
        hasVideo: UInt32,
        edgeThreshold: Float,
        contrastBoost: Float,
        time: Float
    ) {
        self.viewportSize = viewportSize
        self.gridSize = gridSize
        self.videoScale = videoScale
        self.videoOffset = videoOffset
        self.glyphCount = glyphCount
        self.densityCount = densityCount
        self.hasVideo = hasVideo
        self.edgeThreshold = edgeThreshold
        self.contrastBoost = contrastBoost
        self.time = time
    }
}

/// Coordinates Metal pipeline, glyph atlas, video feed, `CADisplayLink`, and desktop window.
@MainActor
public final class ASCIIRenderer: NSObject {
    public let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let pipelineState: MTLRenderPipelineState
    private let glyphAtlas: GlyphAtlas
    private let fallbackTexture: MTLTexture

    private var videoFeed: VideoTextureFeed?
    private var wallpaperWindow: DesktopWallpaperWindow?
    private var displayLink: CADisplayLink?

    private let startTime: CFTimeInterval = CACurrentMediaTime()
    private var isOccluded: Bool = false

    public var targetCols: Int {
        didSet { renderSingleFrame() }
    }

    public var edgeThreshold: Float {
        didSet { renderSingleFrame() }
    }

    public var contrastBoost: Float = 1.15 {
        didSet { renderSingleFrame() }
    }

    public var targetFPS: Int

    public var isManuallyPaused: Bool = false {
        didSet { updatePlaybackState() }
    }

    public init(
        clipURL: URL? = nil,
        targetCols: Int = 160,
        targetFPS: Int = 20,
        edgeThreshold: Float = 0.18
    ) throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw RendererError.metalUnavailable
        }
        guard let queue = device.makeCommandQueue() else {
            throw RendererError.commandQueueUnavailable
        }

        self.device = device
        self.commandQueue = queue
        self.targetCols = targetCols
        self.targetFPS = max(12, targetFPS)
        self.edgeThreshold = edgeThreshold

        self.glyphAtlas = try GlyphAtlas(device: device)
        self.pipelineState = try Self.buildPipeline(device: device)
        self.fallbackTexture = try Self.makeDummyTexture(device: device)

        if let clipURL {
            self.videoFeed = try VideoTextureFeed(url: clipURL, device: device)
        }

        super.init()
    }

    /// Loads `ASCIIShader.metal` from the SwiftPM resource bundle and compiles an `MTLLibrary`.
    public static func loadShaderLibrary(device: MTLDevice) throws -> MTLLibrary {
        guard let url = Bundle.module.url(forResource: "ASCIIShader", withExtension: "metal") else {
            throw RendererError.shaderResourceMissing
        }
        let source = try String(contentsOf: url, encoding: .utf8)
        do {
            return try device.makeLibrary(source: source, options: nil)
        } catch {
            throw RendererError.shaderCompileFailed(error.localizedDescription)
        }
    }

    private static func buildPipeline(device: MTLDevice) throws -> MTLRenderPipelineState {
        let library = try loadShaderLibrary(device: device)
        guard let vertexFn = library.makeFunction(name: "vertex_main"),
              let fragmentFn = library.makeFunction(name: "fragment_main") else {
            throw RendererError.shaderCompileFailed("Missing vertex_main or fragment_main")
        }

        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertexFn
        descriptor.fragmentFunction = fragmentFn
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm

        do {
            return try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            throw RendererError.shaderCompileFailed(error.localizedDescription)
        }
    }

    private static func makeDummyTexture(device: MTLDevice) throws -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: 1,
            height: 1,
            mipmapped: false
        )
        descriptor.usage = [.shaderRead]
        guard let tex = device.makeTexture(descriptor: descriptor) else {
            throw RendererError.metalUnavailable
        }
        var blackPixel: [UInt8] = [0, 0, 0, 255]
        tex.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &blackPixel, bytesPerRow: 4)
        return tex
    }

    public func start(on screen: NSScreen? = NSScreen.screens.first) {
        guard let screen else {
            print("[ASCIIRenderer] No screen available.")
            return
        }

        stop()

        let desktopWindow = DesktopWallpaperWindow(screen: screen) { [weak self] isVisible in
            self?.isOccluded = !isVisible
            self?.updatePlaybackState()
        }
        desktopWindow.metalView.metalLayer?.device = device
        self.wallpaperWindow = desktopWindow

        let link = screen.displayLink(target: self, selector: #selector(handleDisplayLink(_:)))
        let maxFPS = Float(max(12, targetFPS))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 12, maximum: maxFPS, preferred: maxFPS)
        link.add(to: .main, forMode: .common)
        self.displayLink = link

        desktopWindow.show()
        updatePlaybackState()
        renderSingleFrame()
    }

    public func stop() {
        displayLink?.invalidate()
        displayLink = nil
        videoFeed?.pause()
        wallpaperWindow?.close()
        wallpaperWindow = nil
    }

    private func updatePlaybackState() {
        let shouldRun = !isOccluded && !isManuallyPaused
        displayLink?.isPaused = !shouldRun
        if shouldRun {
            videoFeed?.play()
        } else {
            videoFeed?.pause()
        }
    }

    @objc private func handleDisplayLink(_ link: CADisplayLink) {
        renderSingleFrame()
    }

    public func renderSingleFrame() {
        guard let wallpaperWindow,
              let metalLayer = wallpaperWindow.metalView.metalLayer,
              let drawable = metalLayer.nextDrawable() else {
            return
        }

        let viewportPoints = wallpaperWindow.window.frame.size
        let videoTex = videoFeed?.currentTexture()
        let hasVideo = (videoTex != nil)
        let videoSize = videoFeed?.videoSize ?? viewportPoints

        let framing = ASCIIFraming.compute(
            viewportPoints: viewportPoints,
            videoSize: videoSize,
            targetCols: targetCols,
            glyphAspect: glyphAtlas.glyphAspect
        )

        var uniforms = ASCIIUniforms(
            viewportSize: SIMD2<Float>(Float(drawable.texture.width), Float(drawable.texture.height)),
            gridSize: SIMD2<Float>(Float(framing.cols), Float(framing.rows)),
            videoScale: framing.videoScale,
            videoOffset: framing.videoOffset,
            glyphCount: UInt32(glyphAtlas.glyphCount),
            densityCount: UInt32(glyphAtlas.densityCount),
            hasVideo: hasVideo ? 1 : 0,
            edgeThreshold: edgeThreshold,
            contrastBoost: contrastBoost,
            time: Float(CACurrentMediaTime() - startTime)
        )

        let passDescriptor = MTLRenderPassDescriptor()
        passDescriptor.colorAttachments[0].texture = drawable.texture
        passDescriptor.colorAttachments[0].loadAction = .clear
        passDescriptor.colorAttachments[0].storeAction = .store
        passDescriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)

        guard let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: passDescriptor) else {
            return
        }

        encoder.setRenderPipelineState(pipelineState)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<ASCIIUniforms>.stride, index: 0)
        encoder.setFragmentTexture(glyphAtlas.texture, index: 0)
        encoder.setFragmentTexture(videoTex ?? fallbackTexture, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()

        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}
