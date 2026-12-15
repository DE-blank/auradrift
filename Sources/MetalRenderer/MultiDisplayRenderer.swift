import AppKit
import Foundation
import QuartzCore

import AudioReactivity
import ClipAnalysis
import DisplayTopology
import PowerGuard

/// Maps a `DisplayTopology` onto a set of `ScreenRenderer`s (one per display),
/// tearing down and rebuilding renderers as the arrangement changes.
@MainActor
public final class MultiDisplayRenderer {
    private let context: MetalContext
    private var videoFeed: VideoTextureFeed?

    private var renderers: [DisplayID: ScreenRenderer] = [:]
    private var topology: DisplayTopology?
    private var mainReferenceWidth: CGFloat?
    private var powerGuard: PowerGuard
    private var currentAmbientProfile: AmbientProfile?

    // Audio reactivity & power-aware FPS boost state (Nebula clouds only)
    private let audioTap = SystemAudioTap()
    private var audioMonitorTimer: Timer?
    private var isAudioPlaying: Bool = false
    private var accumulatedCloudPhase: Double = 0
    private var lastPhaseTimestamp: CFTimeInterval = CACurrentMediaTime()
    private var baseACFPS: Int

    public private(set) var audioTapStatus: SystemAudioTap.Status = .inactive
    public private(set) var effectiveFPSConfig: AudioFPSPolicy.EffectiveFPS
    public var onAudioStateChanged: ((SystemAudioTap.Status, Bool, AudioFPSPolicy.EffectiveFPS) -> Void)?

    public var currentTopology: DisplayTopology? {
        topology
    }

    public var metalContext: MetalContext {
        context
    }

    public var currentVideoTexture: MTLTexture? {
        videoFeed?.cachedTexture
    }

    public var currentVideoSize: CGSize? {
        videoFeed?.videoSize
    }

    public func resolvedColumns(for role: ScreenRenderer.Role, screenWidth: CGFloat) -> Int {
        resolvedCols(role: role, screenWidth: screenWidth)
    }

    public var targetCols: Int {
        didSet { applyTunables() }
    }

    public var edgeThreshold: Float {
        didSet { applyTunables() }
    }

    public var contrastBoost: Float = 1.15 {
        didSet { applyTunables() }
    }

    public var ambientIntensity: Float = 1.0 {
        didSet { applyTunables() }
    }

    public var ambientMode: AmbientMode = .auto {
        didSet {
            applyTunables()
            refreshAudioCaptureAndFPS()
        }
    }

    public var audioReactivityEnabled: Bool = false {
        didSet {
            if audioReactivityEnabled != oldValue {
                refreshAudioCaptureAndFPS()
            }
        }
    }

    public var audioFPSBoostMode: AudioFPSBoostMode = .autoAC {
        didSet {
            if audioFPSBoostMode != oldValue {
                refreshAudioCaptureAndFPS()
            }
        }
    }

    public var isNebulaModeActive: Bool {
        AmbientMode.resolve(preferred: ambientMode, profile: currentAmbientProfile) == .nebula
    }

    public var isAudioActive: Bool {
        isAudioPlaying
    }

    public var renderTheme: RenderTheme = .auto {
        didSet { applyTunables() }
    }

    public var colorAdjustment: ColorAdjustment = .identity {
        didSet { applyTunables() }
    }

    public var crossfadeEnabled: Bool = false {
        didSet {
            videoFeed?.crossfadeEnabled = crossfadeEnabled
        }
    }

    public var targetFPS: Int {
        didSet {
            baseACFPS = max(1, targetFPS)
            refreshEffectivePowerGuard()
            applyTunables()
            applyPowerDecisions()
        }
    }

    public var isManuallyPaused: Bool = false {
        didSet {
            applyTunables()
            refreshAudioCaptureAndFPS()
        }
    }

    public var powerState: PowerState {
        powerGuard.state
    }

    public init(
        clipURL: URL? = nil,
        targetCols: Int = 160,
        targetFPS: Int = 20,
        edgeThreshold: Float = 0.18
    ) throws {
        self.context = try MetalContext.createDefault()
        self.targetCols = targetCols
        let clampedFPS = max(1, targetFPS)
        self.baseACFPS = clampedFPS
        self.targetFPS = max(12, targetFPS)
        self.edgeThreshold = edgeThreshold
        self.effectiveFPSConfig = AudioFPSPolicy.EffectiveFPS(
            acFPS: clampedFPS,
            batteryFPS: min(12, clampedFPS),
            isBoostedOnAC: false,
            isBoostedOnBattery: false
        )
        self.powerGuard = PowerGuard(
            config: PowerGuardConfig(acFPS: clampedFPS, batteryFPS: min(12, clampedFPS))
        )

        if let clipURL {
            self.videoFeed = try VideoTextureFeed(url: clipURL, device: context.device)
        } else {
            self.videoFeed = nil
        }
    }

    deinit {
        MainActor.assumeIsolated {
            audioMonitorTimer?.invalidate()
            audioMonitorTimer = nil
            audioTap.stop()
            renderers.values.forEach { $0.stop() }
        }
    }

    private func resolvedCols(for renderer: ScreenRenderer) -> Int {
        resolvedCols(role: renderer.role, screenWidth: renderer.screen.frame.width)
    }

    private func resolvedCols(role: ScreenRenderer.Role, screenWidth: CGFloat) -> Int {
        guard role == .ambient, let refWidth = mainReferenceWidth else {
            return targetCols
        }
        return ASCIIFraming.columnsForConsistentCellSize(
            referenceWidth: refWidth,
            referenceCols: targetCols,
            targetWidth: screenWidth
        )
    }

    private func applyTunables() {
        let fps = max(12, max(effectiveFPSConfig.acFPS, effectiveFPSConfig.batteryFPS))
        for renderer in renderers.values {
            let cols = resolvedCols(for: renderer)
            if renderer.targetCols != cols {
                renderer.targetCols = cols
            }
            if renderer.edgeThreshold != edgeThreshold {
                renderer.edgeThreshold = edgeThreshold
            }
            if renderer.contrastBoost != contrastBoost {
                renderer.contrastBoost = contrastBoost
            }
            if renderer.ambientIntensity != ambientIntensity {
                renderer.ambientIntensity = ambientIntensity
            }
            if renderer.ambientMode != ambientMode {
                renderer.ambientMode = ambientMode
            }
            if renderer.renderTheme != renderTheme {
                renderer.renderTheme = renderTheme
            }
            if renderer.colorAdjustment != colorAdjustment {
                renderer.colorAdjustment = colorAdjustment
            }
            if renderer.targetFPS != fps {
                renderer.targetFPS = fps
            }
            if renderer.isManuallyPaused != isManuallyPaused {
                renderer.isManuallyPaused = isManuallyPaused
            }
        }
    }

    public func updatePowerState(_ state: PowerState) {
        powerGuard.updateState(state)
        refreshAudioCaptureAndFPS()
        applyPowerDecisions()
    }

    public func powerDecision(for displayID: DisplayID) -> PowerGuardDecision {
        powerGuard.decision(forDisplay: displayID.rawValue)
    }

    public func updateAmbientProfile(_ profile: AmbientProfile?) {
        currentAmbientProfile = profile
        for renderer in renderers.values {
            renderer.ambientProfile = profile
        }
        refreshAudioCaptureAndFPS()
    }

    public func loadClip(url: URL?) throws {
        videoFeed?.pause()
        let nextFeed: VideoTextureFeed?
        if let url {
            nextFeed = try VideoTextureFeed(url: url, device: context.device, crossfadeEnabled: crossfadeEnabled)
        } else {
            nextFeed = nil
        }
        self.videoFeed = nextFeed

        for renderer in renderers.values {
            renderer.updateVideoFeed(nextFeed)
        }
    }

    private func applyPowerDecisions() {
        for (id, renderer) in renderers {
            renderer.powerDecision = powerGuard.decision(forDisplay: id.rawValue)
        }
    }

    public func updateTopology(_ newTopology: DisplayTopology, screens: [DisplayID: NSScreen], profile: AmbientProfile?) {
        self.topology = newTopology
        self.currentAmbientProfile = profile
        self.mainReferenceWidth = screens[newTopology.mainDisplayID]?.frame.width

        let validIDs = Set(newTopology.displays.map(\.id))
        let activeRawIDs = Set(validIDs.map(\.rawValue))
        powerGuard.setOccludedDisplayIDs(powerGuard.occludedDisplayIDs.intersection(activeRawIDs))

        // Phase 1: tear down every renderer that must go away — vanished, without a
        // backing `NSScreen`, or whose role changed (e.g. main-override moved). All
        // teardowns happen before any creation so the shared `videoFeed` is paused by
        // an outgoing `.main` renderer only before the incoming `.main` renderer
        // starts and resumes it.
        let idsToRemove = renderers.keys.filter { id in
            if !validIDs.contains(id) || screens[id] == nil {
                return true
            }
            let desiredRole: ScreenRenderer.Role = (id == newTopology.mainDisplayID) ? .main : .ambient
            return renderers[id]?.role != desiredRole
        }
        for id in idsToRemove {
            renderers[id]?.stop()
            renderers.removeValue(forKey: id)
        }

        // Phase 2: create/update renderers, main display first for deterministic ordering.
        var nodes = newTopology.displays
        nodes.sort { a, b in
            let aIsMain = (a.id == newTopology.mainDisplayID)
            let bIsMain = (b.id == newTopology.mainDisplayID)
            if aIsMain != bIsMain {
                return aIsMain
            }
            return a.id < b.id
        }

        for node in nodes {
            guard let screen = screens[node.id] else { continue }
            let role: ScreenRenderer.Role = (node.id == newTopology.mainDisplayID) ? .main : .ambient

            if let existing = renderers[node.id] {
                // Survived phase 1, so its role matches; sync screen bounds/scale and ambient inputs.
                existing.updateScreen(screen)
                existing.ambientProfile = profile
                if role == .ambient {
                    existing.inheritedDirection = node.relativePosition?.direction
                }
                continue
            }

            let cols = resolvedCols(role: role, screenWidth: screen.frame.width)
            let renderer = ScreenRenderer(
                screen: screen,
                role: role,
                context: context,
                videoFeed: videoFeed,
                targetCols: cols,
                targetFPS: max(12, targetFPS),
                edgeThreshold: edgeThreshold,
                onOcclusionChange: { [weak self] occluded in
                    guard let self else { return }
                    self.powerGuard.setOccluded(occluded, forDisplay: node.id.rawValue)
                    self.renderers[node.id]?.powerDecision = self.powerGuard.decision(forDisplay: node.id.rawValue)
                }
            )
            renderer.ambientProfile = profile
            renderer.ambientIntensity = ambientIntensity
            renderer.ambientMode = ambientMode
            renderer.renderTheme = renderTheme
            renderer.colorAdjustment = colorAdjustment
            if role == .ambient {
                renderer.inheritedDirection = node.relativePosition?.direction
            }
            renderer.isManuallyPaused = isManuallyPaused
            renderer.powerDecision = powerGuard.decision(forDisplay: node.id.rawValue)
            renderer.audioStateProvider = { [weak self] in
                self?.sampleAudioStateForFrame() ?? (.zero, nil)
            }
            renderers[node.id] = renderer
            renderer.start()
        }

        refreshAudioCaptureAndFPS()
        applyTunables()
        applyPowerDecisions()
    }

    public func start() {
        refreshAudioCaptureAndFPS()
        for renderer in renderers.values {
            renderer.start()
        }
    }

    public func stop() {
        audioMonitorTimer?.invalidate()
        audioMonitorTimer = nil
        audioTap.stop()
        audioTapStatus = .inactive
        isAudioPlaying = false
        for renderer in renderers.values {
            renderer.stop()
        }
    }

    public func renderSingleFrame() {
        for renderer in renderers.values {
            renderer.renderSingleFrame()
        }
    }

    // MARK: - Audio Reactivity & Power-Aware FPS Boost (Nebula Clouds Only)

    private func sampleAudioStateForFrame() -> (signal: AudioCloudSignal, cloudPhase: Float?) {
        let now = CACurrentMediaTime()
        let rawDt = now - lastPhaseTimestamp

        guard audioReactivityEnabled, isNebulaModeActive, audioTapStatus == .running else {
            // Keep cloudPhase in sync with real time, and return nil so each screen
            // uses its exact original `u.time` when audio reactivity is off.
            if rawDt >= 0.004 {
                accumulatedCloudPhase += min(rawDt, 0.1)
                lastPhaseTimestamp = now
            }
            return (.zero, nil)
        }

        let signal = audioTap.currentSignal()
        if rawDt >= 0.004 {
            let dt = min(rawDt, 0.05)
            lastPhaseTimestamp = now
            // Hypnotic Drive: kick transients smoothly propel clouds forward (never backward)
            let speedMultiplier = 1.0 + Double(signal.kickDrive) * 4.5 + Double(signal.macroEnergy) * 1.1
            accumulatedCloudPhase += dt * speedMultiplier
        }
        return (signal, Float(accumulatedCloudPhase))
    }

    private func refreshAudioCaptureAndFPS() {
        let shouldCapture = audioReactivityEnabled
            && isNebulaModeActive
            && !isManuallyPaused
            && !powerGuard.state.isScreenLocked
            && !powerGuard.state.isLowPowerModeEnabled

        if shouldCapture {
            if audioTap.status != .running {
                audioTapStatus = audioTap.start()
            } else {
                audioTapStatus = .running
            }
            startAudioMonitorTimerIfNeeded()
        } else {
            audioMonitorTimer?.invalidate()
            audioMonitorTimer = nil
            if audioTap.status != .inactive {
                audioTap.stop()
            }
            audioTapStatus = .inactive
            isAudioPlaying = false
        }

        refreshEffectivePowerGuard()
        applyTunables()
        applyPowerDecisions()
        onAudioStateChanged?(audioTapStatus, isAudioPlaying, effectiveFPSConfig)
    }

    private func startAudioMonitorTimerIfNeeded() {
        guard audioMonitorTimer == nil else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollAudioActivity()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        audioMonitorTimer = timer
    }

    private func pollAudioActivity() {
        guard audioReactivityEnabled, isNebulaModeActive, audioTapStatus == .running else {
            if isAudioPlaying {
                isAudioPlaying = false
                refreshEffectivePowerGuard()
                applyTunables()
                applyPowerDecisions()
                onAudioStateChanged?(audioTapStatus, isAudioPlaying, effectiveFPSConfig)
            }
            return
        }

        let nowPlaying = audioTap.currentSignal().isActive
        if nowPlaying != isAudioPlaying {
            isAudioPlaying = nowPlaying
            refreshEffectivePowerGuard()
            applyTunables()
            applyPowerDecisions()
            onAudioStateChanged?(audioTapStatus, isAudioPlaying, effectiveFPSConfig)
        }
    }

    private func refreshEffectivePowerGuard() {
        let resolved = AudioFPSPolicy.resolve(
            baseACFPS: baseACFPS,
            baseBatteryFPS: min(12, baseACFPS),
            isAudioReactivityEnabled: audioReactivityEnabled && audioTapStatus == .running,
            isNebulaModeActive: isNebulaModeActive,
            isAudioPlaying: isAudioPlaying,
            boostMode: audioFPSBoostMode
        )
        effectiveFPSConfig = resolved

        let prevState = powerGuard.state
        let prevOccluded = powerGuard.occludedDisplayIDs
        powerGuard = PowerGuard(
            config: PowerGuardConfig(acFPS: resolved.acFPS, batteryFPS: resolved.batteryFPS),
            state: prevState,
            occludedDisplayIDs: prevOccluded
        )
    }
}
