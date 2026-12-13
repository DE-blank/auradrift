import Foundation
import Testing
@testable import ClipAnalysis

@Suite
struct ClipAnalysisTests {

    // MARK: - Helpers

    private func toByte(_ v: Float) -> UInt8 {
        UInt8(min(max(v, 0), 1) * 255 + 0.5)
    }

    /// Builds a synthetic frame by evaluating `fill` for every pixel.
    private func makeFrame(width: Int, height: Int, _ fill: (Int, Int) -> RGBColor) -> FrameBuffer {
        var rgba = [UInt8]()
        rgba.reserveCapacity(width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let c = fill(x, y)
                rgba.append(toByte(c.r))
                rgba.append(toByte(c.g))
                rgba.append(toByte(c.b))
                rgba.append(255)
            }
        }
        return FrameBuffer(width: width, height: height, rgba: rgba)
    }

    /// A sequence of frames with a single bright square dot moving in a straight line.
    private func movingDotFrames(
        stepX: Int,
        stepY: Int,
        count: Int,
        dotSize: Int,
        startX: Int,
        startY: Int,
        size: Int = 48
    ) -> [FrameBuffer] {
        (0..<count).map { f in
            let ox = startX + f * stepX
            let oy = startY + f * stepY
            return makeFrame(width: size, height: size) { x, y in
                let inDot = x >= ox && x < ox + dotSize && y >= oy && y < oy + dotSize
                return inDot ? .white : .black
            }
        }
    }

    // MARK: - 1. Accent color detection

    @Test
    func redGlowYieldsRedAccent() throws {
        let frame = makeFrame(width: 100, height: 100) { x, y in
            let glow = x >= 30 && x < 70 && y >= 30 && y < 70
            return glow ? RGBColor(r: 1, g: 0, b: 0) : RGBColor(r: 0.02, g: 0.02, b: 0.02)
        }
        let accent = try #require(ClipAnalyzer().analyzeSingle(frame).accents.first)
        #expect(accent.r > 0.6)
        #expect(accent.r > accent.g)
        #expect(accent.r > accent.b)
    }

    @Test
    func goldGlowYieldsWarmAccent() throws {
        let frame = makeFrame(width: 100, height: 100) { x, y in
            let glow = x >= 30 && x < 70 && y >= 30 && y < 70
            return glow ? RGBColor(r: 1, g: 0.84, b: 0) : RGBColor(r: 0.02, g: 0.02, b: 0.02)
        }
        let accent = try #require(ClipAnalyzer().analyzeSingle(frame).accents.first)
        #expect(accent.r > 0.6)
        #expect(accent.r > accent.g)
        #expect(accent.r > accent.b)
    }

    @Test
    func greenGlowYieldsGreenAccent() throws {
        let frame = makeFrame(width: 100, height: 100) { x, y in
            let glow = x >= 30 && x < 70 && y >= 30 && y < 70
            return glow ? RGBColor(r: 0, g: 1, b: 0) : RGBColor(r: 0.02, g: 0.02, b: 0.02)
        }
        let accent = try #require(ClipAnalyzer().analyzeSingle(frame).accents.first)
        #expect(accent.g > 0.6)
        #expect(accent.g > accent.r)
        #expect(accent.g > accent.b)
    }

    // MARK: - 2. Motion direction

    @Test
    func upwardMotionYieldsNegativeDy() {
        let frames = movingDotFrames(stepX: 0, stepY: -6, count: 5, dotSize: 6, startX: 21, startY: 42)
        let flow = ClipAnalyzer().analyze(frames: frames).flow
        #expect(flow.dy < 0)
        #expect(abs(flow.dy) > abs(flow.dx))
    }

    @Test
    func downwardMotionYieldsPositiveDy() {
        let frames = movingDotFrames(stepX: 0, stepY: 6, count: 5, dotSize: 6, startX: 21, startY: 0)
        let flow = ClipAnalyzer().analyze(frames: frames).flow
        #expect(flow.dy > 0)
        #expect(abs(flow.dy) > abs(flow.dx))
    }

    @Test
    func rightwardMotionYieldsPositiveDx() {
        let frames = movingDotFrames(stepX: 6, stepY: 0, count: 5, dotSize: 6, startX: 0, startY: 21)
        let flow = ClipAnalyzer().analyze(frames: frames).flow
        #expect(flow.dx > 0)
        #expect(abs(flow.dx) > abs(flow.dy))
    }

    // MARK: - 3. Four-edge profile

    @Test
    func blueTopBandAndDarkBottomBand() {
        let frame = makeFrame(width: 100, height: 100) { x, y in
            y < 20 ? RGBColor(r: 0, g: 0, b: 1) : RGBColor(r: 0, g: 0, b: 0)
        }
        let edges = ClipAnalyzer().analyzeSingle(frame).edges
        #expect(edges.top.color.b > edges.top.color.r)
        #expect(edges.bottom.luminance < 0.1)
        #expect(edges.top.color != edges.bottom.color)
    }

    // MARK: - 4. Particle vs. nebula weighting

    @Test
    func sparseParticlesBeatSmoothGradient() {
        let analyzer = ClipAnalyzer()

        // Isolated bright points on a dark background (sparse particles).
        let particleFrame = makeFrame(width: 100, height: 100) { x, y in
            let dot = x % 20 == 0 && y % 20 == 0
            return dot ? .white : .black
        }
        // Smooth vertical gradient (nebula/aura).
        let gradientFrame = makeFrame(width: 100, height: 100) { _, y in
            let t = Float(y) / 99
            return RGBColor(r: t, g: t, b: t)
        }

        let particles = analyzer.analyzeSingle(particleFrame).particleRatio
        let gradient = analyzer.analyzeSingle(gradientFrame).particleRatio
        #expect(particles > gradient)
    }

    // MARK: - 5. Determinism

    @Test
    func analyzeIsDeterministic() {
        let analyzer = ClipAnalyzer()
        let frames = movingDotFrames(stepX: 3, stepY: -3, count: 6, dotSize: 8, startX: 20, startY: 30)
        #expect(analyzer.analyze(frames: frames) == analyzer.analyze(frames: frames))
    }

    // MARK: - 6. Empty input

    @Test
    func emptyInputYieldsNeutral() {
        #expect(ClipAnalyzer().analyze(frames: []) == .neutral)
    }

    @Test
    func singleFrameHasZeroFlow() {
        let frame = makeFrame(width: 48, height: 48) { _, _ in .white }
        #expect(ClipAnalyzer().analyzeSingle(frame).flow == .zero)
    }

    // MARK: - 7. Non-square frame

    @Test
    func nonSquareFrameProducesProfile() {
        // 16:9 frame: the downsample must preserve the aspect ratio (48×27)
        // and the analysis must complete without crashing.
        let frame = makeFrame(width: 320, height: 180) { x, _ in
            x < 160 ? RGBColor(r: 1, g: 0, b: 0) : RGBColor(r: 0, g: 0, b: 1)
        }
        let profile = ClipAnalyzer().analyzeSingle(frame)
        #expect(profile.accents.count <= 2)
        #expect(profile.meanLuminance > 0)
        #expect(profile.flow == .zero)
    }

    // MARK: - 8. Degenerate buffer

    @Test
    func degenerateBufferIsFlaggedAndYieldsNeutral() {
        // Wrong byte length (4 bytes instead of 10×10×4).
        let bad = FrameBuffer(width: 10, height: 10, rgba: [0, 0, 0, 0])
        #expect(bad.isDegenerate)
        #expect(ClipAnalyzer().analyze(frames: [bad]) == .neutral)
    }

    // MARK: - 9. Accent constraint

    @Test
    func redGlowAccentsWithinBounds() {
        let frame = makeFrame(width: 100, height: 100) { x, y in
            let glow = x >= 30 && x < 70 && y >= 30 && y < 70
            return glow ? RGBColor(r: 1, g: 0, b: 0) : RGBColor(r: 0.02, g: 0.02, b: 0.02)
        }
        let accents = ClipAnalyzer().analyzeSingle(frame).accents
        #expect(accents.count <= 2)
        for accent in accents {
            #expect(accent.r >= 0 && accent.r <= 1)
            #expect(accent.g >= 0 && accent.g <= 1)
            #expect(accent.b >= 0 && accent.b <= 1)
        }
    }

    // MARK: - 10. HSVA roundtrip

    @Test
    func hsvaRoundtrip() {
        let colors: [RGBColor] = [
            RGBColor(r: 1, g: 0, b: 0),
            RGBColor(r: 0, g: 1, b: 0),
            RGBColor(r: 0, g: 0, b: 1),
            RGBColor(r: 0.5, g: 0.5, b: 0.5),
            RGBColor(r: 0.2, g: 0.6, b: 0.9),
            RGBColor(r: 0, g: 0, b: 0),
            RGBColor(r: 1, g: 1, b: 1)
        ]
        let tolerance: Float = 2.0 / 255.0
        for color in colors {
            let roundtrip = RGBColor(hsva: color.hsva)
            #expect(abs(roundtrip.r - color.r) <= tolerance)
            #expect(abs(roundtrip.g - color.g) <= tolerance)
            #expect(abs(roundtrip.b - color.b) <= tolerance)
        }
    }
}
