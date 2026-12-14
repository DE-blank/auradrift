import AppKit
import Foundation
import Metal

import ClipAnalysis
import DisplayTopology
import LockScreenSupport
import MetalRenderer
import PowerGuard

struct LockScreenSyncInput {
    let mode: LockScreenMode
    let clipURL: URL?
    let topology: DisplayTopology?
    let screensByID: [DisplayID: NSScreen]
    let targetCols: Int
    let edgeThreshold: Float
    let contrastBoost: Float
    let ambientIntensity: Float
    let ambientMode: AmbientMode
    let renderTheme: RenderTheme
    let crossfadeEnabled: Bool
    let colorAdjustment: ColorAdjustment
    let ambientProfile: AmbientProfile?
    let acFPS: Int
    let batteryFPS: Int
}

/// Keeps `/Users/Shared/Auradrift/lockscreen/` and macOS's native desktop/lock-screen
/// wallpaper images synchronized with Auradrift's live configuration.
@MainActor
final class LockScreenWallpaperSync {
    private let store: LockScreenSharedStore
    private let snapshotRenderer: OffscreenSnapshotRenderer
    private let resolvedColsProvider: (ScreenRenderer.Role, CGFloat) -> Int
    private let liveTextureProvider: () -> (texture: MTLTexture?, size: CGSize?)

    var savedOriginalWallpapers: [String: String]
    var onError: ((String?) -> Void)?

    private var debounceTimer: Timer?
    private var pendingInput: LockScreenSyncInput?
    private var snapshotGeneration: UInt64 = UInt64(Date().timeIntervalSince1970 * 1000)
    private var cachedClipPath: String?
    private var cachedFallbackTexture: MTLTexture?
    private var cachedFallbackSize: CGSize?

    init(
        store: LockScreenSharedStore,
        metalContext: MetalContext,
        savedOriginalWallpapers: [String: String],
        resolvedColsProvider: @escaping (ScreenRenderer.Role, CGFloat) -> Int,
        liveTextureProvider: @escaping () -> (texture: MTLTexture?, size: CGSize?)
    ) {
        self.store = store
        self.snapshotRenderer = OffscreenSnapshotRenderer(context: metalContext)
        self.savedOriginalWallpapers = savedOriginalWallpapers
        self.resolvedColsProvider = resolvedColsProvider
        self.liveTextureProvider = liveTextureProvider
    }

    @discardableResult
    func captureOriginalWallpapersIfNeeded(screens: [NSScreen]) -> [String: String] {
        for screen in screens {
            guard let uuid = DisplayUUID.uuidString(for: screen) else { continue }
            if savedOriginalWallpapers[uuid] == nil,
               let currentURL = NSWorkspace.shared.desktopImageURL(for: screen) {
                let lockScreenStorePath = store.baseDirectory.path
                if !currentURL.standardizedFileURL.path.hasPrefix(lockScreenStorePath) {
                    savedOriginalWallpapers[uuid] = currentURL.path
                }
            }
        }
        return savedOriginalWallpapers
    }

    func restoreOriginalWallpapers(screens: [NSScreen]) {
        let fm = FileManager.default
        for screen in screens {
            guard let uuid = DisplayUUID.uuidString(for: screen),
                  let path = savedOriginalWallpapers[uuid],
                  fm.fileExists(atPath: path) else {
                continue
            }
            let url = URL(fileURLWithPath: path)
            try? NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: [:])
        }
        savedOriginalWallpapers.removeAll()
    }

    func scheduleSync(input: LockScreenSyncInput, delay: TimeInterval = 0.55) {
        debounceTimer?.invalidate()
        pendingInput = input
        debounceTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.flushPendingSyncIfNeeded()
            }
        }
    }

    func syncNow(input: LockScreenSyncInput) {
        debounceTimer?.invalidate()
        debounceTimer = nil
        pendingInput = nil
        performSync(input: input)
    }

    func flushPendingSyncIfNeeded() {
        debounceTimer?.invalidate()
        debounceTimer = nil
        guard let pendingInput else { return }
        self.pendingInput = nil
        performSync(input: pendingInput)
    }

    private func performSync(input: LockScreenSyncInput) {
        do {
            try store.ensureDirectory()

            let stagedFilename: String?
            if let clipURL = input.clipURL {
                stagedFilename = try store.stageClip(from: clipURL)
            } else {
                store.clearStagedClip()
                stagedFilename = nil
            }

            let screens = NSScreen.screens
            var assignments: [LockScreenDisplayAssignment] = []
            var activeSnapshots: Set<String> = []
            var mainDisplayUUID: String?

            let topology = input.topology
            let orderedNodes: [(id: DisplayID, screen: NSScreen, isMain: Bool, direction: NeighborDirection?)] = {
                let raw: [(id: DisplayID, screen: NSScreen, isMain: Bool, direction: NeighborDirection?)]
                if let topology {
                    raw = topology.displays.compactMap { node in
                        guard let screen = input.screensByID[node.id] else { return nil }
                        let isMain = (node.id == topology.mainDisplayID)
                        return (node.id, screen, isMain, isMain ? nil : node.relativePosition?.direction)
                    }
                } else {
                    raw = screens.enumerated().map { idx, screen in
                        (DisplayID(idx), screen, idx == 0, nil)
                    }
                }
                // Apply non-main (ambient) displays first and main display last so macOS's
                // AllSpacesAndDisplays/SystemDefault fallback always lands on the Main ASCII snapshot.
                return raw.sorted { a, b in
                    if a.isMain != b.isMain {
                        return !a.isMain
                    }
                    return a.id < b.id
                }
            }()

            let shouldSyncStaticWallpaper = (input.mode != .off)
            let resolvedTexturePair: (texture: MTLTexture?, size: CGSize?) = shouldSyncStaticWallpaper
                ? resolveSnapshotTexture(for: input.clipURL)
                : (nil, nil)

            for entry in orderedNodes {
                guard let uuid = DisplayUUID.uuidString(for: entry.screen) else { continue }
                if entry.isMain {
                    mainDisplayUUID = uuid
                }

                let role: ScreenRenderer.Role = entry.isMain ? .main : .ambient
                let cols = resolvedColsProvider(role, entry.screen.frame.width)
                var snapshotFilename: String?

                if shouldSyncStaticWallpaper {
                    snapshotGeneration &+= 1
                    let filename = store.nextSnapshotFilename(displayUUID: uuid, generation: snapshotGeneration)
                    let outURL = store.snapshotURL(for: filename)
                    let scale = entry.screen.backingScaleFactor
                    let pixelWidth = max(1, Int((entry.screen.frame.width * scale).rounded()))
                    let pixelHeight = max(1, Int((entry.screen.frame.height * scale).rounded()))

                    let params = ASCIIFrameRenderParams(
                        role: role,
                        viewportPoints: entry.screen.frame.size,
                        videoSize: resolvedTexturePair.size ?? entry.screen.frame.size,
                        targetCols: cols,
                        edgeThreshold: input.edgeThreshold,
                        contrastBoost: input.contrastBoost,
                        ambientIntensity: input.ambientIntensity,
                        ambientMode: input.ambientMode,
                        renderTheme: input.renderTheme,
                        colorAdjustment: input.colorAdjustment,
                        ambientProfile: input.ambientProfile,
                        inheritedDirection: entry.direction,
                        time: 1.5,
                        videoTexture: resolvedTexturePair.texture,
                        crossfadeTexture: nil,
                        crossfadeAlpha: 0
                    )

                    try snapshotRenderer.renderPNG(
                        pixelWidth: pixelWidth,
                        pixelHeight: pixelHeight,
                        params: params,
                        to: outURL
                    )
                    try NSWorkspace.shared.setDesktopImageURL(outURL, for: entry.screen, options: [:])
                    snapshotFilename = filename
                    activeSnapshots.insert(filename)
                }

                assignments.append(
                    LockScreenDisplayAssignment(
                        displayUUID: uuid,
                        isMain: entry.isMain,
                        targetCols: cols,
                        inheritedDirection: entry.direction,
                        snapshotFilename: snapshotFilename,
                        pointWidth: Double(entry.screen.frame.width),
                        pointHeight: Double(entry.screen.frame.height)
                    )
                )
            }

            if shouldSyncStaticWallpaper {
                store.pruneOldSnapshots(keeping: activeSnapshots)
            } else {
                store.pruneOldSnapshots(keeping: [])
            }

            let state = LockScreenState(
                version: 1,
                mode: input.mode,
                stagedClipFilename: stagedFilename,
                sourceClipPath: input.clipURL?.path,
                targetCols: input.targetCols,
                edgeThreshold: input.edgeThreshold,
                contrastBoost: input.contrastBoost,
                ambientIntensity: input.ambientIntensity,
                ambientMode: input.ambientMode,
                renderTheme: input.renderTheme,
                crossfadeEnabled: input.crossfadeEnabled,
                colorAdjustment: input.colorAdjustment,
                ambientProfile: input.ambientProfile,
                mainDisplayUUID: mainDisplayUUID,
                displays: assignments,
                acFPS: input.acFPS,
                batteryFPS: input.batteryFPS,
                updatedAt: Date().timeIntervalSince1970
            )
            try store.writeState(state)
            onError?(nil)
        } catch {
            onError?("Lock screen sync failed: \(error.localizedDescription)")
        }
    }

    private func resolveSnapshotTexture(for clipURL: URL?) -> (texture: MTLTexture?, size: CGSize?) {
        let live = liveTextureProvider()
        if let tex = live.texture {
            return (tex, live.size)
        }
        guard let clipURL else {
            cachedClipPath = nil
            cachedFallbackTexture = nil
            cachedFallbackSize = nil
            return (nil, nil)
        }
        let standardizedPath = clipURL.standardizedFileURL.path
        if cachedClipPath == standardizedPath, let cachedFallbackTexture {
            return (cachedFallbackTexture, cachedFallbackSize)
        }
        if let loaded = snapshotRenderer.loadSnapshotTexture(from: clipURL) {
            cachedClipPath = standardizedPath
            cachedFallbackTexture = loaded.texture
            cachedFallbackSize = loaded.size
            return (loaded.texture, loaded.size)
        }
        return (nil, nil)
    }
}
