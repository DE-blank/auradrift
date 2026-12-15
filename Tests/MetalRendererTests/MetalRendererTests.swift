import AudioReactivity
import ClipAnalysis
import CoreGraphics
import DisplayTopology
import Foundation
import ImageIO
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
        #expect(MemoryLayout<ASCIIUniforms>.stride == 160)
        #expect(MemoryLayout<ASCIIUniforms>.size == 160)
        #expect(MemoryLayout<ASCIIUniforms>.offset(of: \.ambientFlow) == 56)
        #expect(MemoryLayout<ASCIIUniforms>.offset(of: \.ambientBaseColor) == 64)
        #expect(MemoryLayout<ASCIIUniforms>.offset(of: \.ambientAccentColor) == 80)
        #expect(MemoryLayout<ASCIIUniforms>.offset(of: \.ambientParticleRatio) == 96)
        #expect(MemoryLayout<ASCIIUniforms>.offset(of: \.hasAmbient) == 100)
        #expect(MemoryLayout<ASCIIUniforms>.offset(of: \.ambientIntensity) == 104)
        #expect(MemoryLayout<ASCIIUniforms>.offset(of: \.crossfadeAlpha) == 108)
        #expect(MemoryLayout<ASCIIUniforms>.offset(of: \.ambientMode) == 112)
        #expect(MemoryLayout<ASCIIUniforms>.offset(of: \.isLightTheme) == 116)
        #expect(MemoryLayout<ASCIIUniforms>.offset(of: \.hueShiftRadians) == 120)
        #expect(MemoryLayout<ASCIIUniforms>.offset(of: \.audioCloud) == 128)
        #expect(MemoryLayout<ASCIIUniforms>.offset(of: \.cloudPhase) == 144)
    }

    @Test
    func audioCloudUniformsOnlyApplyInNebulaMode() {
        let hotAudio = AudioCloudSignal(kickDrive: 0.9, macroEnergy: 0.7, subPulse: 0.8, isActive: true)

        let nebulaMain = ASCIIUniforms(
            viewportSize: SIMD2<Float>(1920, 1080),
            gridSize: SIMD2<Float>(160, 45),
            videoScale: SIMD2<Float>(1, 1),
            videoOffset: .zero,
            glyphCount: 14,
            densityCount: 10,
            hasVideo: 1,
            edgeThreshold: 0.18,
            contrastBoost: 1.15,
            time: 1.0,
            ambientMode: .nebula,
            audioSignal: hotAudio,
            cloudPhase: 2.5
        )
        #expect(nebulaMain.audioCloud.x > 0.8)
        #expect(nebulaMain.cloudPhase == 2.5)

        let mirrorMain = ASCIIUniforms(
            viewportSize: SIMD2<Float>(1920, 1080),
            gridSize: SIMD2<Float>(160, 45),
            videoScale: SIMD2<Float>(1, 1),
            videoOffset: .zero,
            glyphCount: 14,
            densityCount: 10,
            hasVideo: 1,
            edgeThreshold: 0.18,
            contrastBoost: 1.15,
            time: 1.0,
            ambientMode: .mirrorWarp,
            audioSignal: hotAudio,
            cloudPhase: 2.5
        )
        #expect(mirrorMain.audioCloud == .zero)
        #expect(mirrorMain.cloudPhase == 1.0)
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
        #expect(MemoryLayout<AmbientUniforms>.stride == 144)
        #expect(MemoryLayout<AmbientUniforms>.size == 144)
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
        #expect(MemoryLayout<AmbientUniforms>.offset(of: \.ambientMode) == 100)
        #expect(MemoryLayout<AmbientUniforms>.offset(of: \.hasVideo) == 104)
        #expect(MemoryLayout<AmbientUniforms>.offset(of: \.isLightTheme) == 108)
        #expect(MemoryLayout<AmbientUniforms>.offset(of: \.hueShiftRadians) == 112)
        #expect(MemoryLayout<AmbientUniforms>.offset(of: \.cloudPhase) == 120)
        #expect(MemoryLayout<AmbientUniforms>.offset(of: \.audioCloud) == 128)
    }

    @Test
    func colorAdjustmentHueRotationAndOverrides() {
        let red = RGBColor(r: 1.0, g: 0.0, b: 0.0)
        // 0 degrees is identity
        let same = ColorAdjustment.rotateHue(red, radians: 0)
        #expect(same == red)
        // 120 degrees shifts red toward green
        let shifted = ColorAdjustment.rotateHue(red, radians: Float.pi * 2.0 / 3.0)
        #expect(shifted.g > 0.85)
        #expect(shifted.r < 0.15)
        // Custom override takes precedence over hue shift
        let custom = RGBColor(r: 0.2, g: 0.4, b: 0.9)
        let adj = ColorAdjustment(hueShiftDegrees: 120, customAccentColor: custom)
        #expect(adj.resolveAccent(defaultColor: red) == custom)
        #expect(adj.resolveBase(defaultColor: red).g > 0.85)
        #expect(adj.colorizeStrength > 0.8)
        // Desaturated/white clip still produces a vivid accent when shifted
        let white = RGBColor(r: 0.95, g: 0.95, b: 0.95)
        let shiftedWhite = ColorAdjustment(hueShiftDegrees: 90).resolveAccent(defaultColor: white)
        #expect(ColorAdjustment.saturation(of: shiftedWhite) > 0.7)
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

    @Test
    func ambientModeAutoResolvesByLuminance() {
        let darkProfile = AmbientProfile(
            baseColor: .black,
            accents: [],
            edges: EdgeProfileSet(
                top: EdgeProfile(color: .black, luminance: 0, variance: 0),
                bottom: EdgeProfile(color: .black, luminance: 0, variance: 0),
                left: EdgeProfile(color: .black, luminance: 0, variance: 0),
                right: EdgeProfile(color: .black, luminance: 0, variance: 0)
            ),
            flow: .zero,
            particleRatio: 0,
            meanLuminance: 0.08
        )
        let brightProfile = AmbientProfile(
            baseColor: .white,
            accents: [],
            edges: darkProfile.edges,
            flow: .zero,
            particleRatio: 0,
            meanLuminance: 0.55
        )

        #expect(AmbientMode.resolve(preferred: .auto, profile: nil) == .nebula)
        #expect(AmbientMode.resolve(preferred: .auto, profile: darkProfile) == .nebula)
        #expect(AmbientMode.resolve(preferred: .auto, profile: brightProfile) == .mirrorWarp)
        #expect(AmbientMode.resolve(preferred: .nebula, profile: brightProfile) == .nebula)
        #expect(AmbientMode.resolve(preferred: .mirrorWarp, profile: darkProfile) == .mirrorWarp)
    }

    @Test
    func crossfadeTimingComputesSmoothFadeWindow() {
        // Before crossfade window -> alpha 0
        let early = CrossfadeTiming.sample(currentTime: 2.0, duration: 5.0, crossfadeDuration: 0.75, frameCount: 10)
        #expect(early.alpha == 0)

        // Midpoint of crossfade window -> alpha ~0.5, middle opening frame
        let mid = CrossfadeTiming.sample(currentTime: 4.625, duration: 5.0, crossfadeDuration: 0.75, frameCount: 10)
        #expect(abs(mid.alpha - 0.5) < 0.001)
        #expect(mid.frameIndex >= 4 && mid.frameIndex <= 5)

        // End of clip -> alpha 1.0, last opening frame
        let end = CrossfadeTiming.sample(currentTime: 5.0, duration: 5.0, crossfadeDuration: 0.75, frameCount: 10)
        #expect(abs(end.alpha - 1.0) < 0.001)
        #expect(end.frameIndex == 9)

        // Very short clip (< 2.5 * crossfadeDuration) -> disabled
        let tooShort = CrossfadeTiming.sample(currentTime: 1.4, duration: 1.5, crossfadeDuration: 0.75, frameCount: 10)
        #expect(tooShort.alpha == 0)
    }

    @Test
    func renderThemeAutoResolvesByLuminance() {
        let edges = EdgeProfileSet(
            top: EdgeProfile(color: .black, luminance: 0, variance: 0),
            bottom: EdgeProfile(color: .black, luminance: 0, variance: 0),
            left: EdgeProfile(color: .black, luminance: 0, variance: 0),
            right: EdgeProfile(color: .black, luminance: 0, variance: 0)
        )
        let darkProfile = AmbientProfile(
            baseColor: .black,
            accents: [],
            edges: edges,
            flow: .zero,
            particleRatio: 0,
            meanLuminance: 0.12
        )
        let brightProfile = AmbientProfile(
            baseColor: .white,
            accents: [],
            edges: edges,
            flow: .zero,
            particleRatio: 0,
            meanLuminance: 0.65
        )

        #expect(RenderTheme.resolve(preferred: .auto, profile: nil) == .dark)
        #expect(RenderTheme.resolve(preferred: .auto, profile: darkProfile) == .dark)
        #expect(RenderTheme.resolve(preferred: .auto, profile: brightProfile) == .light)
        #expect(RenderTheme.resolve(preferred: .dark, profile: brightProfile) == .dark)
        #expect(RenderTheme.resolve(preferred: .light, profile: darkProfile) == .light)
    }

    @Test
    @MainActor
    func offscreenSnapshotRendererWritesValidMainAndAmbientPNGs() throws {
        let context = try MetalContext.createDefault()
        let renderer = OffscreenSnapshotRenderer(context: context)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("auradrift-snapshot-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mainURL = tempDir.appendingPathComponent("main.png")
        let mainParams = ASCIIFrameRenderParams(
            role: .main,
            viewportPoints: CGSize(width: 320, height: 180),
            videoSize: CGSize(width: 320, height: 180),
            targetCols: 120,
            edgeThreshold: 0.18,
            time: 1.0
        )
        try renderer.renderPNG(pixelWidth: 320, pixelHeight: 180, params: mainParams, to: mainURL)

        let mainSource = try #require(CGImageSourceCreateWithURL(mainURL as CFURL, nil))
        let mainImage = try #require(CGImageSourceCreateImageAtIndex(mainSource, 0, nil))
        #expect(mainImage.width == 320)
        #expect(mainImage.height == 180)

        let ambientURL = tempDir.appendingPathComponent("ambient.png")
        let ambientParams = ASCIIFrameRenderParams(
            role: .ambient,
            viewportPoints: CGSize(width: 240, height: 160),
            videoSize: CGSize(width: 240, height: 160),
            targetCols: 80,
            edgeThreshold: 0.18,
            inheritedDirection: .right,
            time: 1.0
        )
        try renderer.renderPNG(pixelWidth: 240, pixelHeight: 160, params: ambientParams, to: ambientURL)

        let ambientSource = try #require(CGImageSourceCreateWithURL(ambientURL as CFURL, nil))
        let ambientImage = try #require(CGImageSourceCreateImageAtIndex(ambientSource, 0, nil))
        #expect(ambientImage.width == 240)
        #expect(ambientImage.height == 160)
    }
}
