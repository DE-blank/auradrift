import AppKit
import Foundation

import ClipAnalysis
import DisplayTopology

/// Maps a `DisplayTopology` onto a set of `ScreenRenderer`s (one per display),
/// tearing down and rebuilding renderers as the arrangement changes.
@MainActor
public final class MultiDisplayRenderer {
    private let context: MetalContext
    private let videoFeed: VideoTextureFeed?

    private var renderers: [DisplayID: ScreenRenderer] = [:]
    private var topology: DisplayTopology?
    private var mainReferenceWidth: CGFloat?

    public var targetCols: Int {
        didSet { applyTunables() }
    }

    public var edgeThreshold: Float {
        didSet { applyTunables() }
    }

    public var contrastBoost: Float = 1.15 {
        didSet { applyTunables() }
    }

    public var targetFPS: Int {
        didSet { applyTunables() }
    }

    public var isManuallyPaused: Bool = false {
        didSet { applyTunables() }
    }

    public init(
        clipURL: URL? = nil,
        targetCols: Int = 160,
        targetFPS: Int = 20,
        edgeThreshold: Float = 0.18
    ) throws {
        self.context = try MetalContext.createDefault()
        self.targetCols = targetCols
        self.targetFPS = max(12, targetFPS)
        self.edgeThreshold = edgeThreshold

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
            if renderer.targetFPS != fps {
                renderer.targetFPS = fps
            }
            if renderer.isManuallyPaused != isManuallyPaused {
                renderer.isManuallyPaused = isManuallyPaused
            }
        }
    }

    public func updateTopology(_ newTopology: DisplayTopology, screens: [DisplayID: NSScreen], profile: AmbientProfile?) {
        self.topology = newTopology
        self.mainReferenceWidth = screens[newTopology.mainDisplayID]?.frame.width

        let validIDs = Set(newTopology.displays.map(\.id))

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
                videoFeed: role == .main ? videoFeed : nil,
                targetCols: cols,
                targetFPS: max(12, targetFPS),
                edgeThreshold: edgeThreshold
            )
            renderer.ambientProfile = profile
            if role == .ambient {
                renderer.inheritedDirection = node.relativePosition?.direction
            }
            renderer.isManuallyPaused = isManuallyPaused
            renderers[node.id] = renderer
            renderer.start()
        }

        applyTunables()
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
