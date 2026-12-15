import Accelerate
import Foundation

/// Allocation-free vDSP real-FFT audio analyzer tuned for the "Hypnotic Drive" Nebula model.
///
/// Uses sample-rate-independent time constants (`tau` in seconds) so 200+ BPM kick drums
/// (270–300 ms period) separate cleanly from compressed bass rumble while macro energy
/// tracks break-vs-drop phrasing smoothly over ~1 second.
public final class AudioCloudAnalyzer {
    public let fftSize: Int
    private let log2n: vDSP_Length
    private let halfN: Int
    private let fftSetup: FFTSetup

    private var ringBuffer: [Float]
    private var ringWriteIndex: Int = 0
    private var filledCount: Int = 0

    private var window: [Float]
    private var windowed: [Float]
    private var realPart: [Float]
    private var imagPart: [Float]
    private var magnitudes: [Float]

    // Dual-speed bass tracking to isolate kick transients above sustained rumble
    private var fastBass: Float = 0
    private var slowBassBaseline: Float = 0
    private var peakBass: Float = 0.05
    private var peakBroad: Float = 0.04

    // Final output envelopes
    private var smoothKickDrive: Float = 0
    private var smoothMacroEnergy: Float = 0
    private var smoothSubPulse: Float = 0

    private var lastTimestamp: TimeInterval?
    private var lastActiveTimestamp: TimeInterval = -1000
    private let activeThreshold: Float
    private let activityHoldSeconds: TimeInterval

    public private(set) var currentSignal: AudioCloudSignal = .zero

    public init(
        fftSize: Int = 1024,
        activeThreshold: Float = 0.004,
        activityHoldSeconds: TimeInterval = 1.5
    ) {
        let validSize = max(256, 1 << Int(round(log2(Double(max(fftSize, 256))))))
        self.fftSize = validSize
        self.log2n = vDSP_Length(round(log2(Double(validSize))))
        self.halfN = validSize / 2
        self.fftSetup = vDSP_create_fftsetup(self.log2n, FFTRadix(kFFTRadix2))!

        self.ringBuffer = [Float](repeating: 0, count: validSize)
        self.window = [Float](repeating: 0, count: validSize)
        vDSP_hann_window(&self.window, vDSP_Length(validSize), Int32(vDSP_HANN_NORM))

        self.windowed = [Float](repeating: 0, count: validSize)
        self.realPart = [Float](repeating: 0, count: self.halfN)
        self.imagPart = [Float](repeating: 0, count: self.halfN)
        self.magnitudes = [Float](repeating: 0, count: self.halfN)
        self.activeThreshold = activeThreshold
        self.activityHoldSeconds = activityHoldSeconds
    }

    deinit {
        vDSP_destroy_fftsetup(fftSetup)
    }

    public func reset() {
        ringBuffer.withUnsafeMutableBufferPointer { $0.initialize(repeating: 0) }
        ringWriteIndex = 0
        filledCount = 0
        fastBass = 0
        slowBassBaseline = 0
        peakBass = 0.05
        peakBroad = 0.04
        smoothKickDrive = 0
        smoothMacroEnergy = 0
        smoothSubPulse = 0
        lastTimestamp = nil
        lastActiveTimestamp = -1000
        currentSignal = .zero
    }

    @discardableResult
    public func process(
        samples: UnsafeBufferPointer<Float>,
        channelCount: Int = 1,
        sampleRate: Double = 48_000,
        timestamp: TimeInterval
    ) -> AudioCloudSignal {
        guard !samples.isEmpty, channelCount >= 1 else {
            return decayWithoutInput(timestamp: timestamp)
        }

        let frameCount = samples.count / channelCount
        guard frameCount > 0 else {
            return decayWithoutInput(timestamp: timestamp)
        }

        let dt: Float
        if let prev = lastTimestamp {
            dt = Float(min(max(timestamp - prev, 0.001), 0.1))
        } else {
            dt = Float(Double(frameCount) / max(sampleRate, 8000.0))
        }
        lastTimestamp = timestamp

        let invChannels = 1.0 / Float(channelCount)
        var sumSquares: Float = 0

        for frame in 0..<frameCount {
            var mono: Float = 0
            let base = frame * channelCount
            for ch in 0..<channelCount {
                mono += samples[base + ch]
            }
            mono *= invChannels
            sumSquares += mono * mono

            ringBuffer[ringWriteIndex] = mono
            ringWriteIndex += 1
            if ringWriteIndex >= fftSize {
                ringWriteIndex = 0
            }
            if filledCount < fftSize {
                filledCount += 1
            }
        }

        let rms = sqrt(sumSquares / Float(frameCount))
        if rms >= activeThreshold {
            lastActiveTimestamp = timestamp
        }
        let isActive = (timestamp - lastActiveTimestamp) <= activityHoldSeconds

        guard filledCount >= fftSize else {
            currentSignal = AudioCloudSignal(
                kickDrive: smoothKickDrive,
                macroEnergy: smoothMacroEnergy,
                subPulse: smoothSubPulse,
                isActive: isActive
            )
            return currentSignal
        }

        // Chronological copy into windowed buffer
        let tailCount = fftSize - ringWriteIndex
        for i in 0..<tailCount {
            windowed[i] = ringBuffer[ringWriteIndex + i]
        }
        for i in 0..<ringWriteIndex {
            windowed[tailCount + i] = ringBuffer[i]
        }

        vDSP_vmul(windowed, 1, window, 1, &windowed, 1, vDSP_Length(fftSize))

        realPart.withUnsafeMutableBufferPointer { realBuf in
            imagPart.withUnsafeMutableBufferPointer { imagBuf in
                var split = DSPSplitComplex(realp: realBuf.baseAddress!, imagp: imagBuf.baseAddress!)
                windowed.withUnsafeBufferPointer { winBuf in
                    winBuf.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: halfN) { complexPtr in
                        vDSP_ctoz(complexPtr, 2, &split, 1, vDSP_Length(halfN))
                    }
                }
                vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &magnitudes, 1, vDSP_Length(halfN))
            }
        }

        let scale = 1.0 / Float(fftSize)
        let binHz = Float(sampleRate) / Float(fftSize)

        // Sub-bass & kick punch (30–115 Hz)
        let kickStart = max(1, Int(30.0 / binHz))
        let kickEnd = min(halfN - 1, max(kickStart, Int(115.0 / binHz)))
        let rawBass = bandAverage(from: kickStart, through: kickEnd, scale: scale)

        // Slow AGC peak tracking (~4 s decay) with safe noise-floor clamp
        let peakDecay = exp(-dt / 4.0)
        peakBass = max(rawBass, max(peakBass * peakDecay, 0.03))
        peakBroad = max(rms, max(peakBroad * peakDecay, 0.03))

        let floorGate: Float = rms < activeThreshold * 0.5 ? 0.0 : 1.0
        let normBass = clamp01(rawBass / peakBass) * floorGate
        let normBroad = clamp01(rms / peakBroad) * floorGate

        // 1. Kick transient extraction on RAW bass before AGC normalization so a kick
        //    jumping above sustained rumble always produces a clean positive spike.
        fastBass = follow(current: fastBass, target: rawBass, dt: dt, attackTau: 0.015, releaseTau: 0.085)
        slowBassBaseline = follow(current: slowBassBaseline, target: rawBass, dt: dt, attackTau: 0.35, releaseTau: 0.45)
        let rawTransient = max(0, fastBass - slowBassBaseline * 0.92)
        let transient = clamp01((rawTransient / peakBass) * 2.4) * floorGate
        let targetKick = clamp01(transient * 0.88 + normBass * 0.14) * floorGate

        // 2. Output envelopes:
        //    - kickDrive: 22 ms attack / 145 ms release -> clean separation at 200–220 BPM (270–300 ms)
        //    - subPulse:  28 ms attack / 155 ms release -> smooth subtle breath
        //    - macroEnergy: 0.75 s attack / 1.25 s release -> stable break vs. drop
        smoothKickDrive = follow(current: smoothKickDrive, target: targetKick, dt: dt, attackTau: 0.022, releaseTau: 0.145)
        smoothSubPulse = follow(current: smoothSubPulse, target: transient * floorGate, dt: dt, attackTau: 0.028, releaseTau: 0.155)
        smoothMacroEnergy = follow(current: smoothMacroEnergy, target: normBroad, dt: dt, attackTau: 0.75, releaseTau: 1.25)

        currentSignal = AudioCloudSignal(
            kickDrive: smoothKickDrive,
            macroEnergy: smoothMacroEnergy,
            subPulse: smoothSubPulse,
            isActive: isActive
        )
        return currentSignal
    }

    @discardableResult
    public func decayWithoutInput(timestamp: TimeInterval) -> AudioCloudSignal {
        let dt: Float
        if let prev = lastTimestamp {
            dt = Float(min(max(timestamp - prev, 0.005), 0.25))
        } else {
            dt = 0.05
        }
        lastTimestamp = timestamp

        smoothKickDrive = follow(current: smoothKickDrive, target: 0, dt: dt, attackTau: 0.05, releaseTau: 0.18)
        smoothSubPulse = follow(current: smoothSubPulse, target: 0, dt: dt, attackTau: 0.05, releaseTau: 0.18)
        smoothMacroEnergy = follow(current: smoothMacroEnergy, target: 0, dt: dt, attackTau: 0.5, releaseTau: 0.9)

        if smoothKickDrive < 0.002 { smoothKickDrive = 0 }
        if smoothSubPulse < 0.002 { smoothSubPulse = 0 }
        if smoothMacroEnergy < 0.002 { smoothMacroEnergy = 0 }

        let isActive = (timestamp - lastActiveTimestamp) <= activityHoldSeconds
        currentSignal = AudioCloudSignal(
            kickDrive: smoothKickDrive,
            macroEnergy: smoothMacroEnergy,
            subPulse: smoothSubPulse,
            isActive: isActive
        )
        return currentSignal
    }

    private func bandAverage(from start: Int, through end: Int, scale: Float) -> Float {
        guard end >= start, start >= 0, end < halfN else { return 0 }
        var sum: Float = 0
        for bin in start...end {
            sum += sqrt(max(magnitudes[bin], 0)) * scale
        }
        return sum / Float(end - start + 1)
    }

    private func follow(current: Float, target: Float, dt: Float, attackTau: Float, releaseTau: Float) -> Float {
        let tau = target > current ? max(attackTau, 0.001) : max(releaseTau, 0.001)
        let alpha = 1.0 - exp(-dt / tau)
        return current + (target - current) * alpha
    }

    private func clamp01(_ v: Float) -> Float {
        min(max(v, 0), 1)
    }
}
