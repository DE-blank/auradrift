import Foundation
import Testing
@testable import PowerGuard

@Suite
struct PowerGuardTests {

    // MARK: - Helpers

    private func state(
        source: PowerSource = .ac,
        lowPowerMode: Bool = false,
        locked: Bool = false
    ) -> PowerState {
        PowerState(source: source, isLowPowerModeEnabled: lowPowerMode, isScreenLocked: locked)
    }

    // MARK: - 1. Source-dependent frame rates

    @Test
    func acVisibleDisplayRunsAt20FPS() {
        #expect(PowerGuardPolicy.targetFPS(for: state(source: .ac), isOccluded: false) == 20)
    }

    @Test
    func batteryVisibleDisplayRunsAt12FPS() {
        #expect(PowerGuardPolicy.targetFPS(for: state(source: .battery), isOccluded: false) == 12)
    }

    // MARK: - 2. Low Power Mode

    @Test
    func lowPowerModeYieldsStaticFrameOnAC() {
        #expect(PowerGuardPolicy.targetFPS(for: state(source: .ac, lowPowerMode: true), isOccluded: false) == 0)
    }

    @Test
    func lowPowerModeYieldsStaticFrameOnBattery() {
        #expect(PowerGuardPolicy.targetFPS(for: state(source: .battery, lowPowerMode: true), isOccluded: false) == 0)
    }

    // MARK: - 3. Occlusion

    @Test
    func occludedDisplayYieldsZeroFPS() {
        #expect(PowerGuardPolicy.targetFPS(for: state(), isOccluded: true) == 0)
    }

    // MARK: - 4. Screen locked / asleep

    @Test
    func lockedScreenYieldsZeroFPS() {
        #expect(PowerGuardPolicy.targetFPS(for: state(locked: true), isOccluded: false) == 0)
    }

    // MARK: - 5. Reason mapping

    @Test
    func decisionReasonsReflectTheDominantCondition() {
        #expect(PowerGuardPolicy.decision(for: state(), isOccluded: false).reason == .active)
        #expect(PowerGuardPolicy.decision(for: state(lowPowerMode: true), isOccluded: false).reason == .lowPowerMode)
        #expect(PowerGuardPolicy.decision(for: state(), isOccluded: true).reason == .occluded)
        #expect(PowerGuardPolicy.decision(for: state(locked: true), isOccluded: false).reason == .screenInactive)
    }

    @Test
    func screenInactiveStopsDisplayLinkButOcclusionOnlyFreezes() {
        let locked = PowerGuardPolicy.decision(for: state(locked: true), isOccluded: false)
        #expect(locked.shouldStopDisplayLink)
        #expect(!locked.isStaticFrame)

        let occluded = PowerGuardPolicy.decision(for: state(), isOccluded: true)
        #expect(!occluded.shouldStopDisplayLink)
        #expect(occluded.isStaticFrame)
    }

    // MARK: - 6. Per-monitor independence

    @Test
    func occlusionPausesOnlyTheOccludedDisplay() {
        var powerGuard = PowerGuard(state: state())
        powerGuard.setOccluded(true, forDisplay: 2)

        #expect(powerGuard.targetFPS(forDisplay: 1) == 20)
        #expect(powerGuard.targetFPS(forDisplay: 2) == 0)
        #expect(powerGuard.isOccluded(2))
        #expect(!powerGuard.isOccluded(1))
    }

    @Test
    func clearingOcclusionResumesTheDisplay() {
        var powerGuard = PowerGuard(state: state(source: .battery))
        powerGuard.setOccluded(true, forDisplay: 3)
        powerGuard.setOccluded(false, forDisplay: 3)

        #expect(powerGuard.targetFPS(forDisplay: 3) == 12)
    }

    @Test
    func replacingOcclusionSetRemovesStaleMarkers() {
        var powerGuard = PowerGuard(state: state())
        powerGuard.setOccludedDisplayIDs([2, 3])
        powerGuard.setOccludedDisplayIDs([3])

        #expect(powerGuard.targetFPS(forDisplay: 2) == 20)
        #expect(powerGuard.targetFPS(forDisplay: 3) == 0)
    }

    // MARK: - 7. State updates

    @Test
    func updatingStateRecomputesEveryDisplay() {
        var powerGuard = PowerGuard(state: state())
        #expect(powerGuard.targetFPS(forDisplay: 1) == 20)

        powerGuard.updateState(state(source: .battery))
        #expect(powerGuard.targetFPS(forDisplay: 1) == 12)

        powerGuard.updateState(state(locked: true))
        #expect(powerGuard.targetFPS(forDisplay: 1) == 0)
    }

    // MARK: - 8. Config

    @Test
    func configCustomizesFrameRates() {
        let config = PowerGuardConfig(acFPS: 30, batteryFPS: 15)
        #expect(PowerGuardPolicy.targetFPS(for: state(source: .ac), isOccluded: false, config: config) == 30)
        #expect(PowerGuardPolicy.targetFPS(for: state(source: .battery), isOccluded: false, config: config) == 15)
    }

    @Test
    func configClampsNegativeFrameRates() {
        let config = PowerGuardConfig(acFPS: -5, batteryFPS: -1)
        #expect(config.acFPS == 0)
        #expect(config.batteryFPS == 0)
    }

    // MARK: - 9. Table-driven regression coverage

    @Test
    func fullFPSMatrixMatchesSpecification() {
        // (source, lowPowerMode, locked, occluded, expectedFPS) — from docs/TESTING.md §1.3.
        let cases: [(PowerSource, Bool, Bool, Bool, Int)] = [
            (.ac, false, false, false, 20),
            (.battery, false, false, false, 12),
            (.ac, true, false, false, 0),
            (.battery, true, false, false, 0),
            (.ac, false, false, true, 0),
            (.battery, false, false, true, 0),
            (.ac, false, true, false, 0),
            (.battery, false, true, true, 0),
        ]

        for (source, lowPower, locked, occluded, expected) in cases {
            let result = PowerGuardPolicy.targetFPS(
                for: state(source: source, lowPowerMode: lowPower, locked: locked),
                isOccluded: occluded
            )
            #expect(result == expected, "source=\(source) lowPower=\(lowPower) locked=\(locked) occluded=\(occluded)")
        }
    }

    // MARK: - 10. Lock Screen Power Policy

    @Test
    func lockScreenPolicyCoversAllModeSourceAndLowPowerCombinations() {
        struct Case {
            let mode: LockScreenMode
            let source: PowerSource
            let lowPower: Bool
            let locked: Bool
            let expectedFPS: Int
            let expectedLive: Bool
        }

        let cases: [Case] = [
            Case(mode: .off, source: .ac, lowPower: false, locked: true, expectedFPS: 0, expectedLive: false),
            Case(mode: .off, source: .battery, lowPower: false, locked: true, expectedFPS: 0, expectedLive: false),
            Case(mode: .staticOnly, source: .ac, lowPower: false, locked: true, expectedFPS: 0, expectedLive: false),
            Case(mode: .staticOnly, source: .battery, lowPower: false, locked: true, expectedFPS: 0, expectedLive: false),
            Case(mode: .liveOnACStaticOnBattery, source: .ac, lowPower: false, locked: true, expectedFPS: 20, expectedLive: true),
            Case(mode: .liveOnACStaticOnBattery, source: .battery, lowPower: false, locked: true, expectedFPS: 0, expectedLive: false),
            Case(mode: .liveOnACStaticOnBattery, source: .ac, lowPower: true, locked: true, expectedFPS: 0, expectedLive: false),
            Case(mode: .alwaysLive, source: .ac, lowPower: false, locked: true, expectedFPS: 20, expectedLive: true),
            Case(mode: .alwaysLive, source: .battery, lowPower: false, locked: true, expectedFPS: 12, expectedLive: true),
            Case(mode: .alwaysLive, source: .battery, lowPower: true, locked: true, expectedFPS: 0, expectedLive: false),
            Case(mode: .alwaysLive, source: .ac, lowPower: true, locked: false, expectedFPS: 0, expectedLive: false)
        ]

        for entry in cases {
            let decision = LockScreenPowerPolicy.decision(
                mode: entry.mode,
                state: state(source: entry.source, lowPowerMode: entry.lowPower, locked: entry.locked)
            )
            #expect(decision.framesPerSecond == entry.expectedFPS)
            #expect(decision.useLiveVideo == entry.expectedLive)
        }
    }
}
