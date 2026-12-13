import Foundation

/// One-shot, pure-math analysis of a clip (or single still) into a compact
/// `AmbientProfile`. No AI, no graphics APIs — everything works on synthetic
/// `FrameBuffer` data and is deterministic.
public struct ClipAnalyzer: Sendable {
    public let config: ClipAnalyzerConfig

    public init(config: ClipAnalyzerConfig = .default) {
        self.config = config
    }

    // MARK: - Public entry points

    /// Analyzes a sequence of frames.
    /// - Empty input returns `.neutral`.
    /// - A single frame yields a static profile with `flow == .zero`.
    /// - Two or more frames additionally estimate motion via block matching.
    /// - Frames flagged `isDegenerate` are skipped; if none remain, `.neutral`.
    public func analyze(frames: [FrameBuffer]) -> AmbientProfile {
        let usable = frames.filter { !$0.isDegenerate }
        guard !usable.isEmpty else { return .neutral }
        let sampled = downsampleAll(usable)
        let selected = stridedSelection(sampled)
        guard !selected.isEmpty else { return .neutral }

        return AmbientProfile(
            baseColor: extractBaseColor(from: selected),
            accents: extractAccents(from: selected),
            edges: edgeProfileSet(from: selected),
            flow: estimateFlow(sampled),
            particleRatio: computeParticleRatio(from: selected),
            meanLuminance: meanLuminance(of: selected)
        )
    }

    /// Convenience alias for the single-frame (static) case.
    public func analyzeSingle(_ frame: FrameBuffer) -> AmbientProfile {
        analyze(frames: [frame])
    }

    // MARK: - Step 1: Downsample

    private struct SampledFrame {
        let cols: Int
        let rows: Int
        let colors: [RGBColor]
        let luma: [Float]
        /// Per-cell `maxLuma - meanLuma`, the bright peak above the local
        /// average — the raw energy feature backing the particle metric.
        let energy: [Float]
    }

    /// Reduces every frame to the same aspect-preserving grid derived from the
    /// first frame, so later steps can compare frames positionally.
    private func downsampleAll(_ frames: [FrameBuffer]) -> [SampledFrame] {
        guard let first = frames.first else { return [] }
        let dims = gridDimensions(width: first.width, height: first.height)
        return frames.map { downsample($0, cols: dims.cols, rows: dims.rows) }
    }

    /// Computes a grid whose longest edge is at most `sampleGrid`, preserving
    /// the frame's aspect ratio.
    private func gridDimensions(width: Int, height: Int) -> (cols: Int, rows: Int) {
        let g = max(1, config.sampleGrid)
        guard width > 0, height > 0 else { return (1, 1) }
        let aspect = Float(height) / Float(width)
        if aspect >= 1 {
            let rows = min(g, height)
            let cols = max(1, min(g, Int((Float(rows) / aspect).rounded())))
            return (cols, rows)
        } else {
            let cols = min(g, width)
            let rows = max(1, min(g, Int((Float(cols) * aspect).rounded())))
            return (cols, rows)
        }
    }

    /// Box-filters a frame down to a `cols`×`rows` sample grid. Reads the raw
    /// RGBA bytes directly (no per-pixel bounds clamping) and tracks, per cell,
    /// both the mean color/luma and the peak luma so the cell's energy
    /// (`maxLuma - meanLuma`) can be derived in one pass.
    private func downsample(_ frame: FrameBuffer, cols: Int, rows: Int) -> SampledFrame {
        let c = max(1, min(cols, frame.width))
        let r = max(1, min(rows, frame.height))
        let rgba = frame.rgba
        let fw = frame.width
        let invByte: Float = 1.0 / 255.0

        var colors: [RGBColor] = []
        colors.reserveCapacity(c * r)
        var energy: [Float] = []
        energy.reserveCapacity(c * r)

        for j in 0..<r {
            let y0 = j * frame.height / r
            let y1 = (j + 1) * frame.height / r
            for i in 0..<c {
                let x0 = i * fw / c
                let x1 = (i + 1) * fw / c
                var sr: Float = 0
                var sg: Float = 0
                var sb: Float = 0
                var maxL: Float = 0
                var n = 0
                for y in y0..<y1 {
                    let rowBase = y * fw * 4
                    for x in x0..<x1 {
                        let index = rowBase + x * 4
                        let fr = Float(rgba[index]) * invByte
                        let fg = Float(rgba[index + 1]) * invByte
                        let fb = Float(rgba[index + 2]) * invByte
                        sr += fr
                        sg += fg
                        sb += fb
                        let l = 0.2126 * fr + 0.7152 * fg + 0.0722 * fb
                        if l > maxL { maxL = l }
                        n += 1
                    }
                }
                let inv = n > 0 ? 1.0 / Float(n) : 0
                let mean = RGBColor(r: sr * inv, g: sg * inv, b: sb * inv)
                colors.append(mean)
                energy.append(max(0, maxL - mean.luma))
            }
        }

        let luma = colors.map { $0.luma }
        return SampledFrame(cols: c, rows: r, colors: colors, luma: luma, energy: energy)
    }

    /// Deterministic strided frame selection used for the color/accent/edge/
    /// particle aggregation. A fixed stride (at most ~8 frames) instead of only
    /// the first frame keeps the profile robust against a transient flash on
    /// frame zero. A single frame still selects itself, so single-frame results
    /// are unchanged.
    private func stridedSelection(_ frames: [SampledFrame]) -> [SampledFrame] {
        guard !frames.isEmpty else { return [] }
        let step = max(1, frames.count / 8)
        return stride(from: 0, to: frames.count, by: step).map { frames[$0] }
    }

    // MARK: - Step 2: Base color & accent extraction

    /// Muted/dark pixels dominate the base color; saturated accents are
    /// de-weighted by `(1 - saturation)`. Aggregated across the selected frames.
    private func extractBaseColor(from frames: [SampledFrame]) -> RGBColor {
        var sr: Float = 0
        var sg: Float = 0
        var sb: Float = 0
        var weightSum: Float = 0

        for frame in frames {
            for color in frame.colors {
                let weight = 1 - color.hsva.s
                sr += color.r * weight
                sg += color.g * weight
                sb += color.b * weight
                weightSum += weight
            }
        }

        guard weightSum > 0 else {
            return plainAverage(of: frames.flatMap { $0.colors })
        }

        let inv = 1.0 / weightSum
        return RGBColor(r: sr * inv, g: sg * inv, b: sb * inv)
    }

    /// Deterministic clustering of high-saturation/high-value pixels into hue
    /// buckets, with bucket counts summed across the selected frames. The
    /// largest buckets become the accent colors (up to two), deduplicated by
    /// hue distance so a single glow isn't split across adjacent buckets.
    private func extractAccents(from frames: [SampledFrame]) -> [RGBColor] {
        let bucketCount = 16
        var counts = [Int](repeating: 0, count: bucketCount)
        var sumR = [Float](repeating: 0, count: bucketCount)
        var sumG = [Float](repeating: 0, count: bucketCount)
        var sumB = [Float](repeating: 0, count: bucketCount)

        for frame in frames {
            for color in frame.colors {
                let hsv = color.hsva
                guard hsv.s >= config.minAccentSaturation, hsv.v >= config.minAccentValue else {
                    continue
                }
                let index = min(bucketCount - 1, Int(hsv.h * Float(bucketCount)))
                counts[index] += 1
                sumR[index] += color.r
                sumG[index] += color.g
                sumB[index] += color.b
            }
        }

        struct Bucket {
            let hue: Float
            let count: Int
            let color: RGBColor
        }

        var buckets: [Bucket] = []
        buckets.reserveCapacity(bucketCount)
        for i in 0..<bucketCount where counts[i] > 0 {
            let inv = 1.0 / Float(counts[i])
            buckets.append(Bucket(
                hue: Float(i) / Float(bucketCount),
                count: counts[i],
                color: RGBColor(r: sumR[i] * inv, g: sumG[i] * inv, b: sumB[i] * inv)
            ))
        }
        // Total order: count descending, then hue descending (larger hue first),
        // so the result is deterministic even when two buckets tie on count.
        buckets.sort { ($0.count, $0.hue) > ($1.count, $1.hue) }

        var accents: [RGBColor] = []
        for bucket in buckets {
            guard accents.count < 2 else { break }
            let duplicate = accents.contains { accent in
                hueDistance(accent.hsva.h, bucket.hue) < 0.12
            }
            if duplicate { continue }
            accents.append(bucket.color)
        }
        return accents
    }

    private func hueDistance(_ a: Float, _ b: Float) -> Float {
        let d = abs(a - b)
        return min(d, 1 - d)
    }

    private func plainAverage(of colors: [RGBColor]) -> RGBColor {
        guard !colors.isEmpty else { return .black }
        var r: Float = 0
        var g: Float = 0
        var b: Float = 0
        for c in colors {
            r += c.r
            g += c.g
            b += c.b
        }
        let inv = 1.0 / Float(colors.count)
        return RGBColor(r: r * inv, g: g * inv, b: b * inv)
    }

    // MARK: - Step 3: Four-edge profile

    /// Accumulator for averaging an `EdgeProfile` across the selected frames.
    private struct EdgeAccum {
        var sr: Float = 0
        var sg: Float = 0
        var sb: Float = 0
        var sl: Float = 0
        var sv: Float = 0
        var n = 0

        mutating func add(_ profile: EdgeProfile) {
            sr += profile.color.r
            sg += profile.color.g
            sb += profile.color.b
            sl += profile.luminance
            sv += profile.variance
            n += 1
        }

        func average() -> EdgeProfile {
            let inv = n > 0 ? 1.0 / Float(n) : 0
            return EdgeProfile(
                color: RGBColor(r: sr * inv, g: sg * inv, b: sb * inv),
                luminance: sl * inv,
                variance: sv * inv
            )
        }
    }

    private func edgeProfileSet(from frames: [SampledFrame]) -> EdgeProfileSet {
        var top = EdgeAccum()
        var bottom = EdgeAccum()
        var left = EdgeAccum()
        var right = EdgeAccum()

        for frame in frames {
            let band = min(config.edgeBand, frame.rows, frame.cols)
            top.add(edgeProfile(rows: 0..<band, cols: 0..<frame.cols, in: frame))
            bottom.add(edgeProfile(rows: (frame.rows - band)..<frame.rows, cols: 0..<frame.cols, in: frame))
            left.add(edgeProfile(rows: 0..<frame.rows, cols: 0..<band, in: frame))
            right.add(edgeProfile(rows: 0..<frame.rows, cols: (frame.cols - band)..<frame.cols, in: frame))
        }

        return EdgeProfileSet(
            top: top.average(),
            bottom: bottom.average(),
            left: left.average(),
            right: right.average()
        )
    }

    private func edgeProfile(rows: Range<Int>, cols: Range<Int>, in frame: SampledFrame) -> EdgeProfile {
        var sr: Float = 0
        var sg: Float = 0
        var sb: Float = 0
        var sl: Float = 0
        var n = 0
        for j in rows {
            for i in cols {
                let index = j * frame.cols + i
                let c = frame.colors[index]
                sr += c.r
                sg += c.g
                sb += c.b
                sl += frame.luma[index]
                n += 1
            }
        }

        guard n > 0 else {
            return EdgeProfile(color: .black, luminance: 0, variance: 0)
        }

        let inv = 1.0 / Float(n)
        let meanLuma = sl * inv
        var varSum: Float = 0
        for j in rows {
            for i in cols {
                let d = frame.luma[j * frame.cols + i] - meanLuma
                varSum += d * d
            }
        }
        return EdgeProfile(color: RGBColor(r: sr * inv, g: sg * inv, b: sb * inv), luminance: meanLuma, variance: varSum * inv)
    }

    // MARK: - Step 4: Motion direction (block matching)

    /// Estimates dominant motion between consecutive frames.
    ///
    /// This is deliberately a simple heuristic: luma is averaged into
    /// `blockSize` blocks and the ±1 block shift minimizing the sum of absolute
    /// differences (SAD) is taken as the per-pair direction. Directions are
    /// averaged into a unit vector and scaled by the mean absolute frame
    /// difference, so `magnitude` equals the average difference while `dx`/`dy`
    /// encode direction (positive `y` = downward).
    private func estimateFlow(_ frames: [SampledFrame]) -> FlowEstimate {
        guard frames.count >= 2 else { return .zero }

        var sumDx: Float = 0
        var sumDy: Float = 0
        var sumDiff: Float = 0
        var pairCount = 0

        for i in 0..<(frames.count - 1) {
            let a = frames[i]
            let b = frames[i + 1]
            let shift = bestShift(from: a, to: b)
            let diff = meanAbsoluteDifference(a, b)

            // Skip pairs with neither a lateral shift nor a meaningful change.
            if shift.dx == 0, shift.dy == 0, diff < config.flowThreshold {
                continue
            }

            sumDx += Float(shift.dx)
            sumDy += Float(shift.dy)
            sumDiff += diff
            pairCount += 1
        }

        guard pairCount > 0 else { return .zero }

        let avgDx = sumDx / Float(pairCount)
        let avgDy = sumDy / Float(pairCount)
        let length = (avgDx * avgDx + avgDy * avgDy).squareRoot()
        guard length > 0 else { return .zero }

        let meanDiff = sumDiff / Float(pairCount)
        return FlowEstimate(dx: avgDx / length * meanDiff, dy: avgDy / length * meanDiff)
    }

    private func bestShift(from a: SampledFrame, to b: SampledFrame) -> (dx: Int, dy: Int) {
        guard a.cols == b.cols, a.rows == b.rows else { return (0, 0) }

        let bs = max(1, config.blockSize)
        let bw = max(1, a.cols / bs)
        let bh = max(1, a.rows / bs)
        let aBlocks = blockGrid(a, bw: bw, bh: bh)
        let bBlocks = blockGrid(b, bw: bw, bh: bh)

        var bestDx = 0
        var bestDy = 0
        var bestSad = Float.infinity
        for dy in -1...1 {
            for dx in -1...1 {
                let sad = sadBetween(aBlocks, bBlocks, bw: bw, bh: bh, dx: dx, dy: dy)
                if sad < bestSad {
                    bestSad = sad
                    bestDx = dx
                    bestDy = dy
                }
            }
        }
        return (bestDx, bestDy)
    }

    private func blockGrid(_ frame: SampledFrame, bw: Int, bh: Int) -> [Float] {
        var blocks = [Float](repeating: 0, count: bw * bh)
        for bj in 0..<bh {
            let y0 = bj * frame.rows / bh
            let y1 = (bj + 1) * frame.rows / bh
            for bi in 0..<bw {
                let x0 = bi * frame.cols / bw
                let x1 = (bi + 1) * frame.cols / bw
                var sum: Float = 0
                var n = 0
                for y in y0..<y1 {
                    for x in x0..<x1 {
                        sum += frame.luma[y * frame.cols + x]
                        n += 1
                    }
                }
                blocks[bj * bw + bi] = n > 0 ? sum / Float(n) : 0
            }
        }
        return blocks
    }

    /// Mean absolute difference between two block grids under a given shift.
    private func sadBetween(_ a: [Float], _ b: [Float], bw: Int, bh: Int, dx: Int, dy: Int) -> Float {
        let x0 = max(0, -dx)
        let x1 = min(bw, bw - dx)
        let y0 = max(0, -dy)
        let y1 = min(bh, bh - dy)
        guard x1 > x0, y1 > y0 else { return .infinity }

        var sad: Float = 0
        var n = 0
        for j in y0..<y1 {
            for i in x0..<x1 {
                let av = a[j * bw + i]
                let bv = b[(j + dy) * bw + (i + dx)]
                sad += abs(av - bv)
                n += 1
            }
        }
        return sad / Float(n)
    }

    private func meanAbsoluteDifference(_ a: SampledFrame, _ b: SampledFrame) -> Float {
        guard a.luma.count == b.luma.count, !a.luma.isEmpty else { return 0 }
        var sum: Float = 0
        for i in 0..<a.luma.count {
            sum += abs(a.luma[i] - b.luma[i])
        }
        return sum / Float(a.luma.count)
    }

    // MARK: - Step 5: Particle vs. nebula weighting

    /// Fraction of sample cells that carry sharp, point-like (high-frequency)
    /// energy — a proxy for sparks/particles versus smooth nebula gradients.
    ///
    /// Each cell's energy (`maxLuma - meanLuma`, computed during downsampling)
    /// is averaged across the selected frames. A cell counts as a particle when
    /// its energy exceeds `config.particleEnergyThreshold` scaled by the scene's
    /// mean luminance. That scaling keeps dark scenes with a few bright sparks
    /// from being misclassified as "no particles": in a dark frame the absolute
    /// luma range is small, so the same spark must clear a proportionally
    /// smaller absolute threshold. A small luminance floor keeps the divisor
    /// stable for near-black frames. The result is clamped to `0...1`.
    private func computeParticleRatio(from frames: [SampledFrame]) -> Float {
        guard let first = frames.first, !first.energy.isEmpty else { return 0 }
        let cellCount = first.energy.count
        var energySum = [Float](repeating: 0, count: cellCount)
        var lumaSum: Float = 0
        var lumaCount = 0
        var validFrames = 0

        for frame in frames {
            guard frame.energy.count == cellCount else { continue }
            for i in 0..<cellCount {
                energySum[i] += frame.energy[i]
            }
            for l in frame.luma {
                lumaSum += l
                lumaCount += 1
            }
            validFrames += 1
        }
        guard validFrames > 0 else { return 0 }

        let invFrames = 1.0 / Float(validFrames)
        let meanLuma = lumaCount > 0 ? lumaSum / Float(lumaCount) : 0

        let luminanceScale = max(meanLuma, 0.02)
        let effectiveThreshold = config.particleEnergyThreshold * luminanceScale

        var high = 0
        for i in 0..<cellCount where energySum[i] * invFrames > effectiveThreshold {
            high += 1
        }

        return min(max(Float(high) / Float(cellCount), 0), 1)
    }

    // MARK: - Step 6: Mean luminance

    private func meanLuminance(of frames: [SampledFrame]) -> Float {
        var sum: Float = 0
        var n = 0
        for frame in frames {
            for l in frame.luma {
                sum += l
                n += 1
            }
        }
        return n > 0 ? sum / Float(n) : 0
    }
}
