import AppKit
import Foundation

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
        didSet { applyTunables() }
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
            let clamped = max(1, targetFPS)
            let prevState = powerGuard.state
            let prevOccluded = powerGuard.occludedDisplayIDs
            powerGuard = PowerGuard(
                config: PowerGuardConfig(acFPS: clamped, batteryFPS: min(12, clamped)),
                state: prevState,
                occludedDisplayIDs: prevOccluded
            )
            applyTunables()
            applyPowerDecisions()
        }
    }

    public var isManuallyPaused: Bool = false {
        didSet { applyTunables() }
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
        self.targetFPS = max(12, targetFPS)
        self.edgeThreshold = edgeThreshold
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
        let fps = max(12, targetFPS)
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
        applyPowerDecisions()
    }

    public func powerDecision(for displayID: DisplayID) -> PowerGuardDecision {
        powerGuard.decision(forDisplay: displayID.rawValue)
    }

    public func updateAmbientProfile(_ profile: AmbientProfile?) {
        for renderer in renderers.values {
            renderer.ambientProfile = profile
        }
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
            renderers[node.id] = renderer
            renderer.start()
        }

        applyTunables()
        applyPowerDecisions()
    }

    public func start() {
        for renderer in renderers.values {
            renderer.start()
        }
    }

    public func stop() {
        for renderer in renderers.values {
            renderer.stop()
        }
    }

    public func renderSingleFrame() {
        for renderer in renderers.values {
            renderer.renderSingleFrame()
        }
    }
}
