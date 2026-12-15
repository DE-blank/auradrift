import Foundation
import simd

/// Musical, flicker-free audio control signals for Nebula cloud reactivity.
///
/// Designed to track fast genres (including 200+ BPM Hard Techno) cleanly:
/// - `kickDrive`: transient kick punch above the running bass rumble, driving smooth forward cloud flow.
/// - `macroEnergy`: slow (~1 s) break-vs-drop envelope controlling cloud richness and accent color.
/// - `subPulse`: gentle, time-bounded kick breath (capped in shader to avoid strobing).
public struct AudioCloudSignal: Sendable, Equatable {
    public var kickDrive: Float
    public var macroEnergy: Float
    public var subPulse: Float
    public var isActive: Bool

    public static let zero = AudioCloudSignal(kickDrive: 0, macroEnergy: 0, subPulse: 0, isActive: false)

    public init(kickDrive: Float, macroEnergy: Float, subPulse: Float, isActive: Bool) {
        self.kickDrive = min(max(kickDrive, 0), 1)
        self.macroEnergy = min(max(macroEnergy, 0), 1)
        self.subPulse = min(max(subPulse, 0), 1)
        self.isActive = isActive
    }

    /// Packed for GPU uniforms: `x = kickDrive, y = macroEnergy, z = subPulse, w = active (0/1)`.
    public var simd4: SIMD4<Float> {
        SIMD4<Float>(kickDrive, macroEnergy, subPulse, isActive ? 1.0 : 0.0)
    }
}

/// Controls how Auradrift adjusts frame rate while audio reactivity is active.
public enum AudioFPSBoostMode: String, Codable, CaseIterable, Sendable {
    /// Boost to 60 FPS on AC power when audio is playing; keep standard FPS on battery and during silence.
    case autoAC
    /// Manual override: boost on both AC and battery when audio is playing (still respects Low Power Mode & occlusion).
    case alwaysOn
    /// Manual override: never boost FPS above standard power limits.
    case off
}

/// Pure policy deciding effective AC/battery target FPS given audio state and user override.
public enum AudioFPSPolicy {
    public static let boostedACFPS: Int = 60
    public static let boostedBatteryFPS: Int = 45

    public struct EffectiveFPS: Equatable, Sendable {
        public let acFPS: Int
        public let batteryFPS: Int
        public let isBoostedOnAC: Bool
        public let isBoostedOnBattery: Bool

        public init(
            acFPS: Int,
            batteryFPS: Int,
            isBoostedOnAC: Bool,
            isBoostedOnBattery: Bool
        ) {
            self.acFPS = acFPS
            self.batteryFPS = batteryFPS
            self.isBoostedOnAC = isBoostedOnAC
            self.isBoostedOnBattery = isBoostedOnBattery
        }
    }

    public static func resolve(
        baseACFPS: Int,
        baseBatteryFPS: Int,
        isAudioReactivityEnabled: Bool,
        isNebulaModeActive: Bool,
        isAudioPlaying: Bool,
        boostMode: AudioFPSBoostMode
    ) -> EffectiveFPS {
        let clampedBaseAC = max(1, baseACFPS)
        let clampedBaseBattery = max(1, baseBatteryFPS)

        guard isAudioReactivityEnabled, isNebulaModeActive, isAudioPlaying else {
            return EffectiveFPS(
                acFPS: clampedBaseAC,
                batteryFPS: clampedBaseBattery,
                isBoostedOnAC: false,
                isBoostedOnBattery: false
            )
        }

        switch boostMode {
        case .off:
            return EffectiveFPS(
                acFPS: clampedBaseAC,
                batteryFPS: clampedBaseBattery,
                isBoostedOnAC: false,
                isBoostedOnBattery: false
            )
        case .autoAC:
            let ac = max(clampedBaseAC, boostedACFPS)
            return EffectiveFPS(
                acFPS: ac,
                batteryFPS: clampedBaseBattery,
                isBoostedOnAC: ac > clampedBaseAC,
                isBoostedOnBattery: false
            )
        case .alwaysOn:
            let ac = max(clampedBaseAC, boostedACFPS)
            let bat = max(clampedBaseBattery, boostedBatteryFPS)
            return EffectiveFPS(
                acFPS: ac,
                batteryFPS: bat,
                isBoostedOnAC: ac > clampedBaseAC,
                isBoostedOnBattery: bat > clampedBaseBattery
            )
        }
    }
}
