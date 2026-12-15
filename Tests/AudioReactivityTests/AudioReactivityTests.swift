import Foundation
import Testing
@testable import AudioReactivity

@Suite
struct AudioReactivityTests {
    private func makeSineWave(frequencyHz: Double, amplitude: Float, sampleRate: Double = 48_000, count: Int = 1024) -> [Float] {
        (0..<count).map { i in
            amplitude * Float(sin(2.0 * Double.pi * frequencyHz * Double(i) / sampleRate))
        }
    }

    @Test
    func analyzerIsolatesFast200BPMKickTransientsAboveRumble() {
        let analyzer = AudioCloudAnalyzer(fftSize: 1024)
        let sampleRate = 48_000.0
        let rumble = makeSineWave(frequencyHz: 55, amplitude: 0.18, sampleRate: sampleRate, count: 1024)
        let kickHit = makeSineWave(frequencyHz: 65, amplitude: 0.75, sampleRate: sampleRate, count: 1024)

        // Establish steady bass rumble baseline (~0.6 s)
        var t = 1.0
        var baselineSignal = AudioCloudSignal.zero
        for _ in 0..<30 {
            baselineSignal = rumble.withUnsafeBufferPointer {
                analyzer.process(samples: $0, sampleRate: sampleRate, timestamp: t)
            }
            t += 0.02
        }

        // Inject a 200 BPM kick punch (60 ms burst)
        var peakKick = AudioCloudSignal.zero
        for _ in 0..<3 {
            peakKick = kickHit.withUnsafeBufferPointer {
                analyzer.process(samples: $0, sampleRate: sampleRate, timestamp: t)
            }
            t += 0.02
        }

        #expect(peakKick.isActive)
        #expect(peakKick.kickDrive > baselineSignal.kickDrive + 0.15)
        #expect(peakKick.subPulse > baselineSignal.subPulse + 0.10)

        // 240 ms later (before the next 200 BPM kick at 300 ms), pulse has relaxed cleanly
        var relaxed = AudioCloudSignal.zero
        for _ in 0..<12 {
            relaxed = rumble.withUnsafeBufferPointer {
                analyzer.process(samples: $0, sampleRate: sampleRate, timestamp: t)
            }
            t += 0.02
        }
        #expect(relaxed.subPulse < peakKick.subPulse * 0.75)
    }

    @Test
    func macroEnergyTracksBreakVsDropSmoothlyAndRespectsSilenceHold() {
        let analyzer = AudioCloudAnalyzer(fftSize: 1024, activeThreshold: 0.005, activityHoldSeconds: 1.5)
        let dropSamples = makeSineWave(frequencyHz: 110, amplitude: 0.6, count: 1024)

        var t = 10.0
        var dropSignal = AudioCloudSignal.zero
        for _ in 0..<50 { // 1 second of sustained drop
            dropSignal = dropSamples.withUnsafeBufferPointer {
                analyzer.process(samples: $0, sampleRate: 48_000, timestamp: t)
            }
            t += 0.02
        }
        #expect(dropSignal.isActive)
        #expect(dropSignal.macroEnergy > 0.45)

        // Silence within hold window -> still active
        let silence = [Float](repeating: 0, count: 1024)
        let held = silence.withUnsafeBufferPointer {
            analyzer.process(samples: $0, sampleRate: 48_000, timestamp: t + 0.5)
        }
        #expect(held.isActive)

        // Silence past hold window -> inactive
        let expired = silence.withUnsafeBufferPointer {
            analyzer.process(samples: $0, sampleRate: 48_000, timestamp: t + 2.0)
        }
        #expect(!expired.isActive)
    }

    @Test
    func fpsBoostPolicyRespectsAutoACAndManualOverrides() {
        let autoAC = AudioFPSPolicy.resolve(
            baseACFPS: 20,
            baseBatteryFPS: 12,
            isAudioReactivityEnabled: true,
            isNebulaModeActive: true,
            isAudioPlaying: true,
            boostMode: .autoAC
        )
        #expect(autoAC.acFPS == AudioFPSPolicy.boostedACFPS)
        #expect(autoAC.batteryFPS == 12)
        #expect(autoAC.isBoostedOnAC)
        #expect(!autoAC.isBoostedOnBattery)

        let alwaysOn = AudioFPSPolicy.resolve(
            baseACFPS: 20,
            baseBatteryFPS: 12,
            isAudioReactivityEnabled: true,
            isNebulaModeActive: true,
            isAudioPlaying: true,
            boostMode: .alwaysOn
        )
        #expect(alwaysOn.acFPS == AudioFPSPolicy.boostedACFPS)
        #expect(alwaysOn.batteryFPS == AudioFPSPolicy.boostedBatteryFPS)
        #expect(alwaysOn.isBoostedOnAC)
        #expect(alwaysOn.isBoostedOnBattery)

        let off = AudioFPSPolicy.resolve(
            baseACFPS: 20,
            baseBatteryFPS: 12,
            isAudioReactivityEnabled: true,
            isNebulaModeActive: true,
            isAudioPlaying: true,
            boostMode: .off
        )
        #expect(off.acFPS == 20)
        #expect(off.batteryFPS == 12)

        let nonNebula = AudioFPSPolicy.resolve(
            baseACFPS: 20,
            baseBatteryFPS: 12,
            isAudioReactivityEnabled: true,
            isNebulaModeActive: false,
            isAudioPlaying: true,
            boostMode: .alwaysOn
        )
        #expect(nonNebula.acFPS == 20)
        #expect(nonNebula.batteryFPS == 12)
    }
}
