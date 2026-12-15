import AppKit
import Foundation
import SwiftUI

import AudioReactivity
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
        let initialAudioReactive = settings.audioReactivityEnabled
        let initialAudioFPSBoost = AudioFPSBoostMode(rawValue: settings.audioFPSBoostMode) ?? .autoAC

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
            renderer.audioFPSBoostMode = initialAudioFPSBoost
            renderer.audioReactivityEnabled = initialAudioReactive
            renderer.onAudioStateChanged = { [weak self] status, isPlaying, effectiveFPS in
                guard let self else { return }
                self.viewModel?.audioTapStatus = status
                self.viewModel?.isAudioPlaying = isPlaying
                self.viewModel?.effectiveFPSConfig = effectiveFPS
                self.syncDisplayDecisions()
            }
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
            audioReactivityEnabled: initialAudioReactive,
            audioFPSBoostMode: initialAudioFPSBoost,
            audioTapStatus: renderer?.audioTapStatus ?? .inactive,
            effectiveFPSConfig: renderer?.effectiveFPSConfig ?? AudioFPSPolicy.EffectiveFPS(acFPS: initialFPS, batteryFPS: min(12, initialFPS), isBoostedOnAC: false, isBoostedOnBattery: false),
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
        audioReactivityEnabled: Bool,
        audioFPSBoostMode: AudioFPSBoostMode,
        audioTapStatus: SystemAudioTap.Status,
        effectiveFPSConfig: AudioFPSPolicy.EffectiveFPS,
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
            audioReactivityEnabled: audioReactivityEnabled,
            audioFPSBoostMode: audioFPSBoostMode,
            audioTapStatus: audioTapStatus,
            effectiveFPSConfig: effectiveFPSConfig,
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
        vm.onAudioReactivityChanged = { [weak self] enabled in
            guard let self else { return }
            self.renderer?.audioReactivityEnabled = enabled
            self.settings.audioReactivityEnabled = enabled
            AppSettingsStore.save(self.settings)
        }
        vm.onAudioFPSBoostModeChanged = { [weak self] mode in
            guard let self else { return }
            self.renderer?.audioFPSBoostMode = mode
            self.settings.audioFPSBoostMode = mode.rawValue
            AppSettingsStore.save(self.settings)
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

    /// High-contrast menu-bar template icon (rounded frame + bold Auradrift wave + crisp dots)
    /// so it stays clearly legible against busy or translucent wallpapers in both Light and Dark menu bars.
    private static func makeMenuBarIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            NSColor.black.setStroke()
            NSColor.black.setFill()

            // Crisp rounded-square badge frame (15x15 centered in 18x18)
            let frameRect = NSRect(x: 1.5, y: 1.5, width: 15.0, height: 15.0)
            let framePath = NSBezierPath(roundedRect: frameRect, xRadius: 3.6, yRadius: 3.6)
            framePath.lineWidth = 1.35
            framePath.stroke()

            // Bold continuous Auradrift sine wave across the badge
            let wavePath = NSBezierPath()
            let steps = 24
            for i in 0...steps {
                let t = CGFloat(i) / CGFloat(steps)
                let x = 3.8 + t * 10.4
                let y = 9.0 + sin(t * .pi * 2.0 + 0.25) * 2.6
                if i == 0 {
                    wavePath.move(to: NSPoint(x: x, y: y))
                } else {
                    wavePath.line(to: NSPoint(x: x, y: y))
                }
            }
            wavePath.lineWidth = 1.85
            wavePath.lineCapStyle = .round
            wavePath.lineJoinStyle = .round
            wavePath.stroke()

            // Two crisp accent dots (ASCII/halftone nod) at the wave crests
            let dots = [
                NSPoint(x: 6.4, y: 5.2),
                NSPoint(x: 11.6, y: 12.8)
            ]
            for center in dots {
                let d: CGFloat = 1.75
                let rect = NSRect(x: center.x - d * 0.5, y: center.y - d * 0.5, width: d, height: d)
                NSBezierPath(ovalIn: rect).fill()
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
            let activeScreen = button.window?.screen ?? NSScreen.main
            let visibleHeight = activeScreen?.visibleFrame.height ?? 800
            viewModel?.maxPopoverHeight = min(max(floor(visibleHeight * 0.80), 420), 860)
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
