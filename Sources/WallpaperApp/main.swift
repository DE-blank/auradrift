import AppKit
import Foundation
import SwiftUI

import ClipAnalysis
import DisplayTopology
import LockScreenSupport
import MetalRenderer
import PowerGuard

struct CLIConfig {
    var clipURL: URL?
    var cols: Int?
    var fps: Int?
    var edgeThreshold: Float?
    var ambientIntensity: Float?

    static func parse(arguments: [String]) -> CLIConfig {
        var config = CLIConfig()
        var index = 1
        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--clip" where index + 1 < arguments.count:
                let rawPath = arguments[index + 1]
                let expanded = NSString(string: rawPath).expandingTildeInPath
                let url = URL(fileURLWithPath: expanded, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true))
                config.clipURL = url.standardizedFileURL
                index += 2
            case "--cols" where index + 1 < arguments.count:
                if let value = Int(arguments[index + 1]), value >= 16 {
                    config.cols = value
                }
                index += 2
            case "--fps" where index + 1 < arguments.count:
                if let value = Int(arguments[index + 1]), value >= 1 {
                    config.fps = value
                }
                index += 2
            case "--edge" where index + 1 < arguments.count:
                if let value = Float(arguments[index + 1]), value >= 0 {
                    config.edgeThreshold = value
                }
                index += 2
            case "--ambient" where index + 1 < arguments.count:
                if let value = Float(arguments[index + 1]), value >= 0 {
                    config.ambientIntensity = value
                }
                index += 2
            default:
                index += 1
            }
        }
        return config
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let config: CLIConfig
    private var renderer: MultiDisplayRenderer?
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var galleryController: ClipGalleryWindowController?
    private let thumbnailCache = ClipThumbnailCache()
    private var viewModel: WallpaperViewModel?
    private var hotplugDebouncer: HotplugDebouncer?
    private var powerObserver: SystemPowerObserver?
    private let overrideStore = UserDefaultsMainOverrideStore()
    private var currentFingerprintSet: Set<DisplayFingerprint> = []
    private var ambientProfile: AmbientProfile?
    private var settings: AppSettings = AppSettingsStore.load()
    private var clipLoadGeneration: UInt64 = 0
    private let lockScreenStore = LockScreenSharedStore()
    private var lockScreenSync: LockScreenWallpaperSync?
    private var wasScreenLocked: Bool = false
    private var activeFPS: Int = 20

    init(config: CLIConfig) {
        self.config = config
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let initialClipURL: URL?
        if let cliClip = config.clipURL {
            initialClipURL = cliClip
        } else if let savedPath = settings.lastClipPath,
                  FileManager.default.fileExists(atPath: savedPath) {
            initialClipURL = URL(fileURLWithPath: savedPath)
        } else {
            initialClipURL = nil
        }

        let initialCols = config.cols ?? settings.targetCols
        let initialFPS = config.fps ?? 20
        self.activeFPS = initialFPS
        let initialEdge = config.edgeThreshold ?? settings.edgeThreshold
        let initialAmbient = config.ambientIntensity ?? settings.ambientIntensity
        let initialAmbientMode = AmbientMode(rawValue: settings.ambientMode) ?? .auto
        let initialRenderTheme = RenderTheme(rawValue: settings.renderTheme) ?? .auto
        let initialCrossfade = settings.crossfadeEnabled

        let initialFolderURL: URL?
        let initialFolderClips: [URL]
        if let savedFolder = settings.libraryFolderPath {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: savedFolder, isDirectory: &isDir), isDir.boolValue {
                let folderURL = URL(fileURLWithPath: savedFolder).standardizedFileURL
                initialFolderURL = folderURL
                initialFolderClips = ClipLibraryScanner.scanFolder(at: folderURL)
            } else {
                initialFolderURL = nil
                initialFolderClips = []
                settings.libraryFolderPath = nil
            }
        } else {
            initialFolderURL = nil
            initialFolderClips = []
        }

        settings.pruneMissingRecentClips()
        if let initialClipURL {
            settings.recordRecentClip(initialClipURL.path)
        }
        settings.lastClipPath = initialClipURL?.path
        settings.targetCols = initialCols
        settings.edgeThreshold = initialEdge
        settings.ambientIntensity = initialAmbient
        settings.ambientMode = initialAmbientMode.rawValue
        settings.renderTheme = initialRenderTheme.rawValue
        settings.crossfadeEnabled = initialCrossfade
        AppSettingsStore.save(settings)

        do {
            let renderer = try MultiDisplayRenderer(
                clipURL: initialClipURL,
                targetCols: initialCols,
                targetFPS: initialFPS,
                edgeThreshold: initialEdge
            )
            let initialColorAdjustment = settings.colorAdjustment
            renderer.ambientIntensity = initialAmbient
            renderer.ambientMode = initialAmbientMode
            renderer.renderTheme = initialRenderTheme
            renderer.crossfadeEnabled = initialCrossfade
            renderer.colorAdjustment = initialColorAdjustment
            self.renderer = renderer

            let lockScreenSync = LockScreenWallpaperSync(
                store: lockScreenStore,
                metalContext: renderer.metalContext,
                savedOriginalWallpapers: settings.savedOriginalWallpaperPaths,
                resolvedColsProvider: { [weak renderer] role, width in
                    renderer?.resolvedColumns(for: role, screenWidth: width) ?? initialCols
                },
                liveTextureProvider: { [weak renderer] in
                    (renderer?.currentVideoTexture, renderer?.currentVideoSize)
                }
            )
            lockScreenSync.onError = { [weak self] message in
                self?.viewModel?.lockScreenError = message
            }
            self.lockScreenSync = lockScreenSync
        } catch {
            fputs("[WallpaperApp] Failed to start renderer: \(error)\n", stderr)
            NSApp.terminate(nil)
            return
        }

        let initialLockScreenMode = LockScreenMode(rawValue: settings.lockScreenMode) ?? .off

        let powerObserver = SystemPowerObserver { [weak self] state in
            guard let self else { return }
            self.renderer?.updatePowerState(state)
            self.viewModel?.powerState = state
            self.syncDisplayDecisions()
            if state.isScreenLocked && !self.wasScreenLocked {
                self.lockScreenSync?.flushPendingSyncIfNeeded()
            }
            self.wasScreenLocked = state.isScreenLocked
        }
        self.powerObserver = powerObserver
        self.wasScreenLocked = powerObserver.currentState.isScreenLocked
        self.renderer?.updatePowerState(powerObserver.currentState)

        setupViewModelAndPopover(
            clipURL: initialClipURL,
            recentClipURLs: settings.recentClipPaths.map { URL(fileURLWithPath: $0) },
            libraryFolderURL: initialFolderURL,
            folderClipURLs: initialFolderClips,
            cols: initialCols,
            edgeThreshold: initialEdge,
            ambientIntensity: initialAmbient,
            ambientMode: initialAmbientMode,
            renderTheme: initialRenderTheme,
            crossfadeEnabled: initialCrossfade,
            colorAdjustment: settings.colorAdjustment,
            lockScreenMode: initialLockScreenMode,
            powerState: powerObserver.currentState
        )

        hotplugDebouncer = HotplugDebouncer(window: 0.25, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshTopology()
            }
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        refreshTopology()

        if let initialClipURL {
            loadAmbientProfile(for: initialClipURL)
        } else {
            syncLockScreen(debounced: false)
        }

        print("[WallpaperApp] Running on \(NSScreen.screens.count) display(s) (cols=\(initialCols), fps=\(initialFPS), edge=\(initialEdge), ambient=\(initialAmbient), power=\(powerObserver.currentState.source.rawValue), lowPower=\(powerObserver.currentState.isLowPowerModeEnabled))")
        if let clip = initialClipURL {
            print("[WallpaperApp] Loaded clip: \(clip.path)")
        } else {
            print("[WallpaperApp] No clip loaded, rendering procedural fallback.")
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        lockScreenSync?.flushPendingSyncIfNeeded()
        powerObserver?.stop()
        powerObserver = nil
        renderer?.stop()
    }

    private func setupViewModelAndPopover(
        clipURL: URL?,
        recentClipURLs: [URL],
        libraryFolderURL: URL?,
        folderClipURLs: [URL],
        cols: Int,
        edgeThreshold: Float,
        ambientIntensity: Float,
        ambientMode: AmbientMode,
        renderTheme: RenderTheme,
        crossfadeEnabled: Bool,
        colorAdjustment: ColorAdjustment,
        lockScreenMode: LockScreenMode,
        powerState: PowerState
    ) {
        let vm = WallpaperViewModel(
            clipURL: clipURL,
            recentClipURLs: recentClipURLs,
            libraryFolderURL: libraryFolderURL,
            folderClipURLs: folderClipURLs,
            targetCols: cols,
            edgeThreshold: edgeThreshold,
            ambientIntensity: ambientIntensity,
            ambientMode: ambientMode,
            renderTheme: renderTheme,
            crossfadeEnabled: crossfadeEnabled,
            colorAdjustment: colorAdjustment,
            lockScreenMode: lockScreenMode,
            screenSaverStatus: ScreenSaverInstaller.currentStatus(),
            powerState: powerState
        )

        vm.onSelectClip = { [weak self] url in
            self?.selectClip(url)
        }
        vm.onSelectFolder = { [weak self] folderURL in
            self?.selectLibraryFolder(folderURL)
        }
        vm.onOpenGallery = { [weak self] in
            self?.openGallery()
        }
        vm.onRemoveRecentClip = { [weak self] url in
            self?.removeRecentClip(url)
        }
        vm.onSelectMainDisplay = { [weak self] displayID in
            self?.selectMainDisplay(displayID)
        }
        vm.onColsChanged = { [weak self] newCols in
            guard let self else { return }
            self.renderer?.targetCols = newCols
            self.settings.targetCols = newCols
            AppSettingsStore.save(self.settings)
            self.syncLockScreen(debounced: true)
        }
        vm.onEdgeThresholdChanged = { [weak self] newEdge in
            guard let self else { return }
            self.renderer?.edgeThreshold = newEdge
            self.settings.edgeThreshold = newEdge
            AppSettingsStore.save(self.settings)
            self.syncLockScreen(debounced: true)
        }
        vm.onAmbientIntensityChanged = { [weak self] newIntensity in
            guard let self else { return }
            self.renderer?.ambientIntensity = newIntensity
            self.settings.ambientIntensity = newIntensity
            AppSettingsStore.save(self.settings)
            self.syncLockScreen(debounced: true)
        }
        vm.onAmbientModeChanged = { [weak self] newMode in
            guard let self else { return }
            self.renderer?.ambientMode = newMode
            self.settings.ambientMode = newMode.rawValue
            AppSettingsStore.save(self.settings)
            self.syncLockScreen(debounced: true)
        }
        vm.onRenderThemeChanged = { [weak self] newTheme in
            guard let self else { return }
            self.renderer?.renderTheme = newTheme
            self.settings.renderTheme = newTheme.rawValue
            AppSettingsStore.save(self.settings)
            self.syncLockScreen(debounced: true)
        }
        vm.onCrossfadeChanged = { [weak self] enabled in
            guard let self else { return }
            self.renderer?.crossfadeEnabled = enabled
            self.settings.crossfadeEnabled = enabled
            AppSettingsStore.save(self.settings)
            self.syncLockScreen(debounced: true)
        }
        vm.onColorAdjustmentChanged = { [weak self] adjustment in
            guard let self else { return }
            self.renderer?.colorAdjustment = adjustment
            self.settings.applyColorAdjustment(adjustment)
            AppSettingsStore.save(self.settings)
            self.syncLockScreen(debounced: true)
        }
        vm.onLockScreenModeChanged = { [weak self] newMode in
            self?.updateLockScreenMode(newMode)
        }
        vm.onInstallScreenSaver = { [weak self] in
            self?.installScreenSaverAndOpenSettings()
        }
        vm.onOpenScreenSaverSettings = {
            ScreenSaverInstaller.openScreenSaverSettings()
        }
        vm.onStartScreenSaverNow = { [weak self] in
            self?.lockScreenSync?.flushPendingSyncIfNeeded()
            self?.popover?.performClose(nil)
            ScreenSaverInstaller.startScreenSaverNow()
        }
        vm.onTogglePause = { [weak self] in
            guard let self, let renderer = self.renderer else { return }
            renderer.isManuallyPaused.toggle()
            self.viewModel?.isPaused = renderer.isManuallyPaused
        }
        vm.onQuit = {
            NSApp.terminate(nil)
        }
        self.viewModel = vm

        let popover = NSPopover()
        popover.behavior = .transient
        let hosting = NSHostingController(rootView: MenuBarPopoverView(viewModel: vm, thumbnailCache: thumbnailCache))
        hosting.sizingOptions = .preferredContentSize
        popover.contentViewController = hosting
        self.popover = popover

        self.galleryController = ClipGalleryWindowController(viewModel: vm, thumbnailCache: thumbnailCache)

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = Self.makeMenuBarIcon()
            button.imagePosition = .imageOnly
            button.toolTip = "Auradrift"
            button.setAccessibilityLabel("Auradrift")
            button.target = self
            button.action = #selector(togglePopover(_:))
        }
        self.statusItem = item
    }

    /// Minimalist halftone dot-and-dash wave template icon matching the Auradrift app icon.
    private static func makeMenuBarIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            let cols = 7
            let startX: CGFloat = 2.0
            let stepX: CGFloat = 2.33
            let rowStep: CGFloat = 2.55

            for col in 0..<cols {
                let t = Double(col) / Double(cols - 1)
                let x = startX + CGFloat(col) * stepX
                let centerY: CGFloat = 9.0 + CGFloat(sin(t * .pi * 2.0 + 0.35) * 2.75)
                let edgeFade: CGFloat = (col == 0 || col == cols - 1) ? 0.65 : 1.0

                for row in -1...1 {
                    let y = centerY + CGFloat(row) * rowStep
                    let isCore = (row == 0)
                    let alpha: CGFloat = (isCore ? 1.0 : 0.58) * edgeFade
                    NSColor.labelColor.withAlphaComponent(alpha).setFill()

                    // Alternate crisp dots and micro-dashes along the wave (matching the app icon)
                    if isCore && (col == 2 || col == 4) {
                        let rect = NSRect(x: x - 1.1, y: y - 0.62, width: 2.2, height: 1.24)
                        NSBezierPath(roundedRect: rect, xRadius: 0.62, yRadius: 0.62).fill()
                    } else {
                        let d: CGFloat = isCore ? (1.55 * (edgeFade < 1 ? 0.85 : 1.0)) : 1.05
                        let rect = NSRect(x: x - d * 0.5, y: y - d * 0.5, width: d, height: d)
                        NSBezierPath(ovalIn: rect).fill()
                    }
                }
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    private func selectClip(_ url: URL?) {
        guard let renderer else { return }
        let resolvedURL = url?.standardizedFileURL
        do {
            try renderer.loadClip(url: resolvedURL)
            viewModel?.clipError = nil
        } catch {
            viewModel?.clipError = "Failed to load: \(error)"
            return
        }

        viewModel?.clipURL = resolvedURL
        settings.lastClipPath = resolvedURL?.path
        if let resolvedURL {
            settings.recordRecentClip(resolvedURL.path)
            viewModel?.recentClipURLs = settings.recentClipPaths.map { URL(fileURLWithPath: $0) }
        }
        AppSettingsStore.save(settings)

        clipLoadGeneration &+= 1
        if let resolvedURL {
            loadAmbientProfile(for: resolvedURL)
        } else {
            ambientProfile = nil
            viewModel?.ambientProfile = nil
            renderer.updateAmbientProfile(nil)
            syncLockScreen(debounced: false)
        }
    }

    private func removeRecentClip(_ url: URL) {
        settings.removeRecentClip(url.path)
        AppSettingsStore.save(settings)
        viewModel?.recentClipURLs = settings.recentClipPaths.map { URL(fileURLWithPath: $0) }
    }

    private func selectLibraryFolder(_ folderURL: URL) {
        let resolved = folderURL.standardizedFileURL
        let clips = ClipLibraryScanner.scanFolder(at: resolved)
        settings.libraryFolderPath = resolved.path
        AppSettingsStore.save(settings)

        viewModel?.libraryFolderURL = resolved
        viewModel?.folderClipURLs = clips
        if viewModel?.clipURL == nil, let first = clips.first {
            selectClip(first)
        }
    }

    private func openGallery() {
        popover?.performClose(nil)
        if let folderURL = viewModel?.libraryFolderURL {
            viewModel?.folderClipURLs = ClipLibraryScanner.scanFolder(at: folderURL)
        }
        galleryController?.show()
    }

    private func loadAmbientProfile(for url: URL) {
        clipLoadGeneration &+= 1
        let generation = clipLoadGeneration
        Task {
            let profile = await ClipProfileLoader.loadProfile(from: url)
            await MainActor.run {
                guard self.clipLoadGeneration == generation else { return }
                self.ambientProfile = profile
                self.viewModel?.ambientProfile = profile
                self.renderer?.updateAmbientProfile(profile)
                self.syncLockScreen(debounced: false)
            }
        }
    }

    private func selectMainDisplay(_ displayID: DisplayID) {
        guard !currentFingerprintSet.isEmpty else { return }
        overrideStore.setOverride(displayID, for: currentFingerprintSet)
        refreshTopology()
    }

    private func refreshTopology() {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }

        let descriptors = ScreenDescriptorFactory.descriptors(from: screens)
        let screenMap = ScreenDescriptorFactory.screenMap(from: screens)
        let primaryID = descriptors.first?.id
        let fingerprintSet = Set(descriptors.map(\.fingerprint))
        self.currentFingerprintSet = fingerprintSet

        let override = overrideStore.override(for: fingerprintSet)
        let topology = TopologyEngine.compute(
            descriptors: descriptors,
            mainOverride: override,
            primaryID: primaryID
        )

        renderer?.updateTopology(topology, screens: screenMap, profile: ambientProfile)
        viewModel?.topology = topology
        syncDisplayDecisions()
        syncLockScreen(debounced: true)
    }

    private func updateLockScreenMode(_ mode: LockScreenMode) {
        let screens = NSScreen.screens
        if mode == .off {
            lockScreenSync?.restoreOriginalWallpapers(screens: screens)
            settings.savedOriginalWallpaperPaths = lockScreenSync?.savedOriginalWallpapers ?? [:]
        } else if let lockScreenSync {
            settings.savedOriginalWallpaperPaths = lockScreenSync.captureOriginalWallpapersIfNeeded(screens: screens)
        }
        settings.lockScreenMode = mode.rawValue
        AppSettingsStore.save(settings)
        viewModel?.lockScreenMode = mode
        viewModel?.screenSaverStatus = ScreenSaverInstaller.currentStatus()
        syncLockScreen(debounced: false)
    }

    private func installScreenSaverAndOpenSettings() {
        do {
            try ScreenSaverInstaller.installOrUpdate()
            viewModel?.lockScreenError = nil
            viewModel?.screenSaverStatus = ScreenSaverInstaller.currentStatus()
            ScreenSaverInstaller.openScreenSaverSettings()
        } catch {
            viewModel?.lockScreenError = error.localizedDescription
            viewModel?.screenSaverStatus = ScreenSaverInstaller.currentStatus()
        }
    }

    private func syncLockScreen(debounced: Bool) {
        guard let lockScreenSync, let renderer else { return }
        let mode = LockScreenMode(rawValue: settings.lockScreenMode) ?? .off
        if mode != .off {
            let updatedOriginals = lockScreenSync.captureOriginalWallpapersIfNeeded(screens: NSScreen.screens)
            if updatedOriginals != settings.savedOriginalWallpaperPaths {
                settings.savedOriginalWallpaperPaths = updatedOriginals
                AppSettingsStore.save(settings)
            }
        }
        let screensByID = ScreenDescriptorFactory.screenMap(from: NSScreen.screens)
        let input = LockScreenSyncInput(
            mode: mode,
            clipURL: viewModel?.clipURL,
            topology: renderer.currentTopology,
            screensByID: screensByID,
            targetCols: renderer.targetCols,
            edgeThreshold: renderer.edgeThreshold,
            contrastBoost: renderer.contrastBoost,
            ambientIntensity: renderer.ambientIntensity,
            ambientMode: renderer.ambientMode,
            renderTheme: renderer.renderTheme,
            crossfadeEnabled: renderer.crossfadeEnabled,
            colorAdjustment: renderer.colorAdjustment,
            ambientProfile: ambientProfile,
            acFPS: activeFPS,
            batteryFPS: min(12, activeFPS)
        )
        if debounced {
            lockScreenSync.scheduleSync(input: input)
        } else {
            lockScreenSync.syncNow(input: input)
        }
    }

    private func syncDisplayDecisions() {
        guard let renderer, let topology = renderer.currentTopology else { return }
        var decisions: [DisplayID: PowerGuardDecision] = [:]
        for node in topology.displays {
            decisions[node.id] = renderer.powerDecision(for: node.id)
        }
        viewModel?.displayDecisions = decisions
    }

    @objc private func screenParametersChanged() {
        hotplugDebouncer?.receive(ScreenDescriptorFactory.descriptors(from: NSScreen.screens))
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let popover, let button = statusItem?.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            viewModel?.screenSaverStatus = ScreenSaverInstaller.currentStatus()
            syncDisplayDecisions()
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let config = CLIConfig.parse(arguments: CommandLine.arguments)
    let delegate = AppDelegate(config: config)
    app.delegate = delegate
    app.run()
}
