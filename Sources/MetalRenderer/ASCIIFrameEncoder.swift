import CoreGraphics
import Foundation
import Metal
import simd

import AudioReactivity
import ClipAnalysis
import DisplayTopology

/// Complete set of parameters required to encode a single ASCII or Ambient Metal frame.
public struct ASCIIFrameRenderParams {
    public var role: ScreenRenderer.Role
    public var viewportPoints: CGSize
    public var videoSize: CGSize
    public var targetCols: Int
    public var edgeThreshold: Float
    public var contrastBoost: Float
    public var ambientIntensity: Float
    public var ambientMode: AmbientMode
    public var renderTheme: RenderTheme
    public var colorAdjustment: ColorAdjustment
    public var ambientProfile: AmbientProfile?
    public var inheritedDirection: NeighborDirection?
    public var time: Float
    public var videoTexture: MTLTexture?
    public var crossfadeTexture: MTLTexture?
    public var crossfadeAlpha: Float
    public var audioSignal: AudioCloudSignal
    public var cloudPhase: Float?

    public init(
        role: ScreenRenderer.Role,
        viewportPoints: CGSize,
        videoSize: CGSize,
        targetCols: Int,
        edgeThreshold: Float,
        contrastBoost: Float = 1.15,
        ambientIntensity: Float = 1.0,
        ambientMode: AmbientMode = .auto,
        renderTheme: RenderTheme = .auto,
        colorAdjustment: ColorAdjustment = .identity,
        ambientProfile: AmbientProfile? = nil,
        inheritedDirection: NeighborDirection? = nil,
        time: Float = 0,
        videoTexture: MTLTexture? = nil,
        crossfadeTexture: MTLTexture? = nil,
        crossfadeAlpha: Float = 0,
        audioSignal: AudioCloudSignal = .zero,
        cloudPhase: Float? = nil
    ) {
        self.role = role
        self.viewportPoints = viewportPoints
        self.videoSize = videoSize
        self.targetCols = targetCols
        self.edgeThreshold = edgeThreshold
        self.contrastBoost = contrastBoost
        self.ambientIntensity = ambientIntensity
        self.ambientMode = ambientMode
        self.renderTheme = renderTheme
        self.colorAdjustment = colorAdjustment
        self.ambientProfile = ambientProfile
        self.inheritedDirection = inheritedDirection
        self.time = time
        self.videoTexture = videoTexture
        self.crossfadeTexture = crossfadeTexture
        self.crossfadeAlpha = crossfadeAlpha
        self.audioSignal = audioSignal
        self.cloudPhase = cloudPhase
    }
}

/// Shared Metal render-pass encoder used by `ScreenRenderer`, `OffscreenSnapshotRenderer`,
/// and `AuradriftScreenSaverView` so every surface renders identically.
public enum ASCIIFrameEncoder {
    @MainActor
    @discardableResult
    public static func encode(
        context: MetalContext,
        commandBuffer: MTLCommandBuffer,
        targetTexture: MTLTexture,
        params: ASCIIFrameRenderParams
    ) -> Bool {
        let framing = ASCIIFraming.compute(
            viewportPoints: params.viewportPoints,
            videoSize: params.videoSize,
            targetCols: params.targetCols,
            glyphAspect: context.glyphAtlas.glyphAspect
        )

        let passDescriptor = MTLRenderPassDescriptor()
        passDescriptor.colorAttachments[0].texture = targetTexture
        passDescriptor.colorAttachments[0].loadAction = .clear
        passDescriptor.colorAttachments[0].storeAction = .store
        passDescriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)

        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: passDescriptor) else {
            return false
        }

        let viewportSize = SIMD2<Float>(Float(targetTexture.width), Float(targetTexture.height))
        switch params.role {
        case .main:
            encodeMain(context: context, encoder: encoder, viewportSize: viewportSize, framing: framing, params: params)
        case .ambient:
            encodeAmbient(context: context, encoder: encoder, framing: framing, params: params)
        }

        encoder.endEncoding()
        return true
    }

    @MainActor
    private static func encodeMain(
        context: MetalContext,
        encoder: MTLRenderCommandEncoder,
        viewportSize: SIMD2<Float>,
        framing: ASCIIFraming,
        params: ASCIIFrameRenderParams
    ) {
        let hasVideo = (params.videoTexture != nil)
        let resolvedMode = AmbientMode.resolve(preferred: params.ambientMode, profile: params.ambientProfile)
        let resolvedTheme = RenderTheme.resolve(preferred: params.renderTheme, profile: params.ambientProfile)

        var uniforms = ASCIIUniforms(
            viewportSize: viewportSize,
            gridSize: SIMD2<Float>(Float(framing.cols), Float(framing.rows)),
            videoScale: framing.videoScale,
            videoOffset: framing.videoOffset,
            glyphCount: UInt32(context.glyphAtlas.glyphCount),
            densityCount: UInt32(context.glyphAtlas.densityCount),
            hasVideo: hasVideo ? 1 : 0,
            edgeThreshold: params.edgeThreshold,
            contrastBoost: params.contrastBoost,
            time: params.time,
            ambientProfile: params.ambientProfile,
            ambientIntensity: params.ambientIntensity,
            crossfadeAlpha: params.crossfadeAlpha,
            ambientMode: resolvedMode,
            theme: resolvedTheme,
            colorAdjustment: params.colorAdjustment,
            audioSignal: params.audioSignal,
            cloudPhase: params.cloudPhase
        )

        encoder.setRenderPipelineState(context.mainPipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<ASCIIUniforms>.stride, index: 0)
        encoder.setFragmentTexture(context.glyphAtlas.texture, index: 0)
        encoder.setFragmentTexture(params.videoTexture ?? context.fallbackTexture, index: 1)
        encoder.setFragmentTexture(params.crossfadeTexture ?? context.fallbackTexture, index: 2)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

    @MainActor
    private static func encodeAmbient(
        context: MetalContext,
        encoder: MTLRenderCommandEncoder,
        framing: ASCIIFraming,
        params: ASCIIFrameRenderParams
    ) {
        let facingEdge = params.inheritedDirection.map { AmbientEdgeRouting.facingEdge(for: $0) } ?? .none
        let inheritedEdge: EdgeProfile?
        if let direction = params.inheritedDirection, let profile = params.ambientProfile {
            inheritedEdge = AmbientEdgeRouting.edgeProfile(for: direction, in: profile)
        } else {
            inheritedEdge = nil
        }

        let resolvedMode = AmbientMode.resolve(preferred: params.ambientMode, profile: params.ambientProfile)
        let resolvedTheme = RenderTheme.resolve(preferred: params.renderTheme, profile: params.ambientProfile)

        var uniforms = AmbientUniforms(
            gridSize: SIMD2<Float>(Float(framing.cols), Float(framing.rows)),
            profile: params.ambientProfile,
            inheritedEdge: inheritedEdge,
            facingEdge: facingEdge,
            time: params.time,
            glyphCount: context.glyphAtlas.glyphCount,
            densityCount: context.glyphAtlas.densityCount,
            ambientIntensity: params.ambientIntensity,
            ambientMode: resolvedMode,
            hasVideo: params.videoTexture != nil,
            theme: resolvedTheme,
            colorAdjustment: params.colorAdjustment,
            cloudPhase: params.cloudPhase,
            audioSignal: params.audioSignal
        )

        encoder.setRenderPipelineState(context.ambientPipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<AmbientUniforms>.stride, index: 0)
        encoder.setFragmentTexture(context.glyphAtlas.texture, index: 0)
        encoder.setFragmentTexture(params.videoTexture ?? context.fallbackTexture, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }
}
