import CoreGraphics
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
        let library = try ASCIIRenderer.loadShaderLibrary(device: device)

        #expect(library.makeFunction(name: "vertex_main") != nil)
        #expect(library.makeFunction(name: "fragment_main") != nil)
    }

    @Test
    func uniformsStrideMatchesMetalAlignment() {
        #expect(MemoryLayout<ASCIIUniforms>.stride == 64)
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
}
