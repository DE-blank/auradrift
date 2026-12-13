import ClipAnalysis
import CoreGraphics
import DisplayTopology
import Metal
import Testing
@testable import MetalRenderer

@Suite
struct MetalRendererTests {
    @Test
    func glyphAtlasCreatesValidR8UnormTexture() throws {
        let device = try #require(MTLCreateSystemDefaultDevice(), "Metal device required")
        let atlas = try GlyphAtlas(device: device)

        #expect(atlas.glyphCount == 14)
        #expect(atlas.densityCount == 10)
        #expect(atlas.texture.pixelFormat == .r8Unorm)
        #expect(atlas.texture.mipmapLevelCount > 1)
        #expect(atlas.texture.width == GlyphAtlas.cellWidth * 14)
        #expect(atlas.texture.height == GlyphAtlas.cellHeight)
        #expect(abs(atlas.glyphAspect - 0.5) < 0.001)
    }

    @Test
    @MainActor
    func asciiShaderCompilesFromBundle() throws {
        let device = try #require(MTLCreateSystemDefaultDevice(), "Metal device required")
        let library = try MetalContext.loadShaderLibrary(device: device)

        #expect(library.makeFunction(name: "vertex_main") != nil)
        #expect(library.makeFunction(name: "fragment_main") != nil)
    }

    @Test
    func uniformsStrideMatchesMetalAlignment() {
        #expect(MemoryLayout<ASCIIUniforms>.stride == 112)
        #expect(MemoryLayout<ASCIIUniforms>.size == 112)
        #expect(MemoryLayout<ASCIIUniforms>.offset(of: \.ambientFlow) == 56)
        #expect(MemoryLayout<ASCIIUniforms>.offset(of: \.ambientBaseColor) == 64)
        #expect(MemoryLayout<ASCIIUniforms>.offset(of: \.ambientAccentColor) == 80)
        #expect(MemoryLayout<ASCIIUniforms>.offset(of: \.ambientParticleRatio) == 96)
        #expect(MemoryLayout<ASCIIUniforms>.offset(of: \.hasAmbient) == 100)
        #expect(MemoryLayout<ASCIIUniforms>.offset(of: \.ambientIntensity) == 104)
        #expect(MemoryLayout<ASCIIUniforms>.offset(of: \._padding) == 108)
    }

    @Test
    @MainActor
    func ambientShaderCompilesFromBundle() throws {
        let device = try #require(MTLCreateSystemDefaultDevice(), "Metal device required")
        let library = try MetalContext.loadAmbientShaderLibrary(device: device)

        #expect(library.makeFunction(name: "vertex_ambient") != nil)
        #expect(library.makeFunction(name: "fragment_ambient") != nil)
    }

    @Test
    func ambientUniformsStrideMatchesMetalAlignment() {
        // Layout: float4 = 16 B (align 16), float2 = 8 B (align 8), float = 4 B,
        // uint32 = 4 B. Offsets: gridSize 0, baseColor 16, accentColor 32,
        // edgeColor 48, edgeLuminance 64, particleRatio 68, flow 72, time 80,
        // glyphCount 84, densityCount 88, edgeDirection 92, _pad 96 (full float4,
        // offsets 96-112) -> size == stride == 112.
        #expect(MemoryLayout<AmbientUniforms>.stride == 112)
        #expect(MemoryLayout<AmbientUniforms>.size == 112)
    }

    @Test
    func ambientUniformsOffsetsMatchMetalLayout() {
        #expect(MemoryLayout<AmbientUniforms>.offset(of: \.baseColor) == 16)
        #expect(MemoryLayout<AmbientUniforms>.offset(of: \.edgeColor) == 48)
        #expect(MemoryLayout<AmbientUniforms>.offset(of: \.edgeLuminance) == 64)
        #expect(MemoryLayout<AmbientUniforms>.offset(of: \.particleRatio) == 68)
        #expect(MemoryLayout<AmbientUniforms>.offset(of: \.flow) == 72)
        #expect(MemoryLayout<AmbientUniforms>.offset(of: \.time) == 80)
        #expect(MemoryLayout<AmbientUniforms>.offset(of: \.glyphCount) == 84)
        #expect(MemoryLayout<AmbientUniforms>.offset(of: \.densityCount) == 88)
        #expect(MemoryLayout<AmbientUniforms>.offset(of: \.edgeDirection) == 92)
        #expect(MemoryLayout<AmbientUniforms>.offset(of: \.ambientIntensity) == 96)
    }

    @Test
    func ambientEdgeRoutingTable() {
        #expect(AmbientEdgeRouting.facingEdge(for: .left) == .right)
        #expect(AmbientEdgeRouting.facingEdge(for: .right) == .left)
        #expect(AmbientEdgeRouting.facingEdge(for: .above) == .bottom)
        #expect(AmbientEdgeRouting.facingEdge(for: .below) == .top)

        let profile = AmbientProfile(
            baseColor: .black,
            accents: [],
            edges: EdgeProfileSet(
                top: EdgeProfile(color: .white, luminance: 0.25, variance: 0),
                bottom: EdgeProfile(color: .black, luminance: 0, variance: 0),
                left: EdgeProfile(color: .black, luminance: 0, variance: 0),
                right: EdgeProfile(color: .black, luminance: 0, variance: 0)
            ),
            flow: .zero,
            particleRatio: 0,
            meanLuminance: 0
        )

        #expect(AmbientEdgeRouting.edgeProfile(for: .above, in: profile) == profile.edges.top)
    }

    @Test
    @MainActor
    func metalContextCreatesBothPipelines() throws {
        let context = try MetalContext.createDefault()

        // `createDefault()` builds both pipelines and throws on failure, so the
        // `try` above is the assertion. Probe the provisioned resources to keep
        // this test non-tautological.
        #expect(context.device.makeCommandQueue() != nil)
        #expect(context.fallbackTexture.width == 1)
    }

    @Test
    func asciiFramingAcrossAllFourAspectRatios() {
        let video16x9 = CGSize(width: 640, height: 360)
        let glyphAspect: Float = 0.5

        // 1. Standard 16:9 -> exact full coverage
        let f16x9 = ASCIIFraming.compute(
            viewportPoints: CGSize(width: 2560, height: 1440),
            videoSize: video16x9,
            targetCols: 160,
            glyphAspect: glyphAspect
        )
        #expect(f16x9.cols == 160)
        #expect(f16x9.rows == 45)
        #expect(abs(f16x9.videoScale.x - 1.0) < 0.001)
        #expect(abs(f16x9.videoScale.y - 1.0) < 0.001)
        #expect(abs(f16x9.videoOffset.x - 0.0) < 0.001)
        #expect(abs(f16x9.videoOffset.y - 0.0) < 0.001)

        // 2. MacBook 16:10 (1512x982) -> centered vertically, full width
        let fMacBook = ASCIIFraming.compute(
            viewportPoints: CGSize(width: 1512, height: 982),
            videoSize: video16x9,
            targetCols: 160,
            glyphAspect: glyphAspect
        )
        #expect(fMacBook.cols == 160)
        #expect(fMacBook.rows == 52)
        #expect(abs(fMacBook.videoScale.x - 1.0) < 0.001)
        #expect(fMacBook.videoScale.y < 1.0)
        #expect(abs(fMacBook.videoOffset.x - 0.0) < 0.001)
        #expect(abs((fMacBook.videoOffset.y * 2.0 + fMacBook.videoScale.y) - 1.0) < 0.001)

        // 3. Portrait 9:16 (1440x2560) -> centered vertically, tall grid
        let fPortrait = ASCIIFraming.compute(
            viewportPoints: CGSize(width: 1440, height: 2560),
            videoSize: video16x9,
            targetCols: 120,
            glyphAspect: glyphAspect
        )
        #expect(fPortrait.cols == 120)
        #expect(fPortrait.rows == 107)
        #expect(abs(fPortrait.videoScale.x - 1.0) < 0.001)
        let expectedPortraitScaleY = Float((9.0 / 16.0) / (16.0 / 9.0))
        #expect(abs(fPortrait.videoScale.y - expectedPortraitScaleY) < 0.002)
        #expect(abs((fPortrait.videoOffset.y * 2.0 + fPortrait.videoScale.y) - 1.0) < 0.001)

        // 4. Ultrawide 21:9 (3440x1440) -> full height, centered horizontally
        let fUltrawide = ASCIIFraming.compute(
            viewportPoints: CGSize(width: 3440, height: 1440),
            videoSize: video16x9,
            targetCols: 220,
            glyphAspect: glyphAspect
        )
        #expect(fUltrawide.cols == 220)
        #expect(fUltrawide.rows == 46)
        #expect(fUltrawide.videoScale.x < 1.0)
        #expect(abs(fUltrawide.videoScale.y - 1.0) < 0.001)
        #expect(abs((fUltrawide.videoOffset.x * 2.0 + fUltrawide.videoScale.x) - 1.0) < 0.001)
        #expect(abs(fUltrawide.videoOffset.y - 0.0) < 0.001)

        // 5. High-density 560 cols on 16:9
        let fDense = ASCIIFraming.compute(
            viewportPoints: CGSize(width: 2560, height: 1440),
            videoSize: video16x9,
            targetCols: 560,
            glyphAspect: glyphAspect
        )
        #expect(fDense.cols == 560)
        #expect(fDense.rows == 158)
    }

    @Test
    func consistentCellSizeAcrossMixedDisplays() {
        // Same logical width (Retina vs Non-Retina 2560pt) -> identical column count.
        #expect(
            ASCIIFraming.columnsForConsistentCellSize(
                referenceWidth: 2560,
                referenceCols: 560,
                targetWidth: 2560
            ) == 560
        )

        // 16:9 main (2560pt, 560 cols) + 9:16 portrait (1440pt) -> 315 cols.
        #expect(
            ASCIIFraming.columnsForConsistentCellSize(
                referenceWidth: 2560,
                referenceCols: 560,
                targetWidth: 1440
            ) == 315
        )

        // Ultrawide main (3440pt, 560 cols) + MacBook (1512pt) -> 246 cols.
        #expect(
            ASCIIFraming.columnsForConsistentCellSize(
                referenceWidth: 3440,
                referenceCols: 560,
                targetWidth: 1512
            ) == 246
        )

        // Very narrow target width clamps to minimum 16.
        #expect(
            ASCIIFraming.columnsForConsistentCellSize(
                referenceWidth: 3440,
                referenceCols: 560,
                targetWidth: 20
            ) == 16
        )
    }
}
