import Foundation
import Metal

/// Shared Metal resources reused by every `ScreenRenderer` in a multi-display setup:
/// a single `MTLDevice`, command queue, glyph atlas, both render pipelines, and a
/// 1x1 black fallback texture.
@MainActor
public final class MetalContext {
    public let device: MTLDevice
    public let commandQueue: MTLCommandQueue
    public let glyphAtlas: GlyphAtlas
    public let mainPipeline: MTLRenderPipelineState
    public let ambientPipeline: MTLRenderPipelineState
    public let fallbackTexture: MTLTexture

    public init(device: MTLDevice) throws {
        guard let commandQueue = device.makeCommandQueue() else {
            throw RendererError.commandQueueUnavailable
        }
        self.device = device
        self.commandQueue = commandQueue
        self.glyphAtlas = try GlyphAtlas(device: device)
        self.mainPipeline = try Self.buildMainPipeline(device: device)
        self.ambientPipeline = try Self.buildAmbientPipeline(device: device)
        self.fallbackTexture = try Self.makeFallbackTexture(device: device)
    }

    /// Resolves a shader file across the `MetalRenderer` owning bundle first (essential
    /// when hosted inside `.saver` / plugin bundles where `Bundle.main` is the host process),
    /// then `Bundle.main`, and finally SwiftPM's `Bundle.module`.
    private static func shaderURL(forResource name: String, withExtension ext: String) -> URL? {
        let classBundle = Bundle(for: MetalContext.self)
        let candidateBundles: [Bundle] = (classBundle == Bundle.main) ? [classBundle] : [classBundle, .main]
        for bundle in candidateBundles {
            if let resourceBundleURL = bundle.resourceURL?.appendingPathComponent("auradrift_MetalRenderer.bundle"),
               let nestedBundle = Bundle(url: resourceBundleURL),
               let url = nestedBundle.url(forResource: name, withExtension: ext) {
                return url
            }
            if let url = bundle.url(forResource: name, withExtension: ext) {
                return url
            }
        }
        return Bundle.module.url(forResource: name, withExtension: ext)
    }

    /// Loads `ASCIIShader.metal` from the MetalRenderer resource bundle and compiles an `MTLLibrary`.
    public static func loadShaderLibrary(device: MTLDevice) throws -> MTLLibrary {
        guard let url = Self.shaderURL(forResource: "ASCIIShader", withExtension: "metal") else {
            throw RendererError.shaderResourceMissing
        }
        let source = try String(contentsOf: url, encoding: .utf8)
        do {
            return try device.makeLibrary(source: source, options: nil)
        } catch {
            throw RendererError.shaderCompileFailed(error.localizedDescription)
        }
    }

    /// Loads `AmbientShader.metal` from the MetalRenderer resource bundle and compiles an `MTLLibrary`.
    public static func loadAmbientShaderLibrary(device: MTLDevice) throws -> MTLLibrary {
        guard let url = Self.shaderURL(forResource: "AmbientShader", withExtension: "metal") else {
            throw RendererError.shaderResourceMissing
        }
        let source = try String(contentsOf: url, encoding: .utf8)
        do {
            return try device.makeLibrary(source: source, options: nil)
        } catch {
            throw RendererError.shaderCompileFailed(error.localizedDescription)
        }
    }

    private static func buildMainPipeline(device: MTLDevice) throws -> MTLRenderPipelineState {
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

    private static func buildAmbientPipeline(device: MTLDevice) throws -> MTLRenderPipelineState {
        let library = try loadAmbientShaderLibrary(device: device)
        guard let vertexFn = library.makeFunction(name: "vertex_ambient"),
              let fragmentFn = library.makeFunction(name: "fragment_ambient") else {
            throw RendererError.shaderCompileFailed("Missing vertex_ambient or fragment_ambient")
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

    private static func makeFallbackTexture(device: MTLDevice) throws -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: 1,
            height: 1,
            mipmapped: false
        )
        descriptor.usage = [.shaderRead]
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw RendererError.metalUnavailable
        }
        var blackPixel: [UInt8] = [0, 0, 0, 255]
        texture.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &blackPixel, bytesPerRow: 4)
        return texture
    }

    public static func createDefault() throws -> MetalContext {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw RendererError.metalUnavailable
        }
        return try MetalContext(device: device)
    }
}
