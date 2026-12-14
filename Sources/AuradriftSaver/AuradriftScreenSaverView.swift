import AppKit
import CoreGraphics
import Foundation
import ImageIO
import IOKit.ps
import Metal
import QuartzCore
import ScreenSaver

import ClipAnalysis
import DisplayTopology
import LockScreenSupport
import MetalRenderer
import PowerGuard

@MainActor
private enum SharedSaverMetalContext {
    static var cached: MetalContext?

    static func resolve() -> MetalContext? {
        if let cached {
            return cached
        }
        guard let created = try? MetalContext.createDefault() else {
            return nil
        }
        cached = created
        return created
    }
}

/// Process-wide reference-counted `VideoTextureFeed` cache so multi-display lock screens
/// share a single hardware video decoder instead of decoding once per screen.
@MainActor
private final class SaverVideoFeedRegistry {
    static let shared = SaverVideoFeedRegistry()

    private struct Key: Hashable {
        let path: String
        let crossfade: Bool
    }

    private final class Entry {
        let feed: VideoTextureFeed
        var refCount: Int = 0

        init(feed: VideoTextureFeed) {
            self.feed = feed
        }
    }

    private var entries: [Key: Entry] = [:]

    func acquire(url: URL, crossfadeEnabled: Bool, device: MTLDevice) -> VideoTextureFeed? {
        let key = Key(path: url.standardizedFileURL.path, crossfade: crossfadeEnabled)
        if let existing = entries[key] {
            existing.refCount += 1
            return existing.feed
        }
        guard let feed = try? VideoTextureFeed(url: url, device: device, crossfadeEnabled: crossfadeEnabled) else {
            return nil
        }
        let entry = Entry(feed: feed)
        entry.refCount = 1
        entries[key] = entry
        return feed
    }

    func release(url: URL, crossfadeEnabled: Bool) {
        let key = Key(path: url.standardizedFileURL.path, crossfade: crossfadeEnabled)
        guard let entry = entries[key] else { return }
        entry.refCount -= 1
        if entry.refCount <= 0 {
            entry.feed.pause()
            entries.removeValue(forKey: key)
        }
    }
}

@objc(AuradriftScreenSaverView)
public final class AuradriftScreenSaverView: ScreenSaverView {
    private let store = LockScreenSharedStore()
    private var metalContext: MetalContext?
    private let metalView: MetalHostView
    private let snapshotImageLayer = CALayer()

    private var currentState: LockScreenState?
    private var activeVideoFeed: VideoTextureFeed?
    private var activeFeedURL: URL?
    private var activeFeedCrossfade: Bool = false
    private var staticFallbackTexture: MTLTexture?
    private var staticFallbackVideoSize: CGSize?

    private var startTime: CFTimeInterval = CACurrentMediaTime()
    private var shouldAnimateFrames: Bool = false
    private var isRunning: Bool = false
    private var lastResolvedBoundsSize: CGSize = .zero
    private var frameTimer: Timer?
    private var resolvedRole: ScreenRenderer.Role = .main
    private var resolvedCols: Int = 560
    private var resolvedInheritedDirection: NeighborDirection?

    private var powerSourceRunLoopSource: CFRunLoopSource?
    private var lowPowerObserver: NSObjectProtocol?
    private var stateChangeObserver: NSObjectProtocol?
    private var configureSheetWindow: NSWindow?

    public override init?(frame: NSRect, isPreview: Bool) {
        self.metalView = MetalHostView(frame: NSRect(origin: .zero, size: frame.size))
        super.init(frame: frame, isPreview: isPreview)

        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor

        metalView.autoresizingMask = [.width, .height]
        addSubview(metalView)

        snapshotImageLayer.frame = bounds
        snapshotImageLayer.contentsGravity = .resizeAspectFill
        snapshotImageLayer.masksToBounds = true
        snapshotImageLayer.isHidden = true
        layer?.addSublayer(snapshotImageLayer)

        animationTimeInterval = 1.0 / 20.0
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        MainActor.assumeIsolated {
            teardown()
        }
    }

    public override func layout() {
        super.layout()
        metalView.frame = bounds
        metalView.syncLayerScale()
        snapshotImageLayer.frame = bounds
        snapshotImageLayer.contentsScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        if isRunning,
           bounds.width > 1,
           bounds.height > 1,
           abs(bounds.width - lastResolvedBoundsSize.width) > 1 || abs(bounds.height - lastResolvedBoundsSize.height) > 1 {
            applyConfigurationAndRender()
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        metalView.syncLayerScale()
        snapshotImageLayer.contentsScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        if isRunning {
            applyConfigurationAndRender()
        }
    }

    public override func startAnimation() {
        super.startAnimation()
        isRunning = true
        startTime = CACurrentMediaTime()
        registerObservers()
        applyConfigurationAndRender()
    }

    public override func stopAnimation() {
        isRunning = false
        teardown()
        super.stopAnimation()
    }

    public override func animateOneFrame() {
        guard isRunning, shouldAnimateFrames, frameTimer == nil else { return }
        renderMetalFrame()
    }

    public override var hasConfigureSheet: Bool {
        true
    }

    public override var configureSheet: NSWindow? {
        if let configureSheetWindow {
            return configureSheetWindow
        }
        let window = buildConfigureSheet()
        self.configureSheetWindow = window
        return window
    }

    // MARK: - Configuration & Power Routing

    private func applyConfigurationAndRender() {
        lastResolvedBoundsSize = bounds.size
        let state = store.readState()
        self.currentState = state

        if metalContext == nil {
            metalContext = SharedSaverMetalContext.resolve()
            if let device = metalContext?.device {
                metalView.metalLayer?.device = device
            }
        }
        metalView.syncLayerScale()

        guard let state else {
            releaseVideoFeed()
            staticFallbackTexture = nil
            staticFallbackVideoSize = nil
            snapshotImageLayer.contents = nil
            snapshotImageLayer.isHidden = true
            metalView.isHidden = false
            shouldAnimateFrames = isPreview
            animationTimeInterval = isPreview ? (1.0 / 20.0) : 3600.0
            resolvedRole = .main
            resolvedCols = isPreview ? 220 : 480
            resolvedInheritedDirection = nil
            updateFrameTimer(fps: isPreview ? 20 : nil)
            if isPreview {
                renderMetalFrame()
            }
            return
        }

        let assignment = resolveDisplayAssignment(in: state)
        if isPreview {
            resolvedRole = .main
            resolvedCols = min(state.targetCols, 240)
            resolvedInheritedDirection = nil
        } else if let assignment {
            resolvedRole = assignment.isMain ? .main : .ambient
            resolvedCols = assignment.targetCols
            resolvedInheritedDirection = assignment.inheritedDirection
        } else {
            resolvedRole = .main
            resolvedCols = state.targetCols
            resolvedInheritedDirection = nil
        }

        if state.mode == .off && !isPreview {
            releaseVideoFeed()
            staticFallbackTexture = nil
            staticFallbackVideoSize = nil
            snapshotImageLayer.contents = nil
            snapshotImageLayer.isHidden = true
            metalView.isHidden = true
            shouldAnimateFrames = false
            animationTimeInterval = 3600.0
            updateFrameTimer(fps: nil)
            return
        }

        let powerState = readPowerState()
        let effectiveMode: LockScreenMode = isPreview ? .alwaysLive : state.mode
        let decision = LockScreenPowerPolicy.decision(
            mode: effectiveMode,
            state: powerState,
            config: PowerGuardConfig(acFPS: state.acFPS, batteryFPS: state.batteryFPS)
        )

        if decision.useLiveVideo {
            snapshotImageLayer.contents = nil
            snapshotImageLayer.isHidden = true
            metalView.isHidden = false
            staticFallbackTexture = nil
            staticFallbackVideoSize = nil

            let resolvedAmbientMode = AmbientMode.resolve(preferred: state.ambientMode, profile: state.ambientProfile)
            let needsVideo = (resolvedRole == .main) || (resolvedAmbientMode == .mirrorWarp)
            if needsVideo, let clipURL = store.clipURL(for: state), let device = metalContext?.device {
                acquireVideoFeed(url: clipURL, crossfadeEnabled: state.crossfadeEnabled, device: device)
                activeVideoFeed?.play()
            } else {
                releaseVideoFeed()
            }

            let fps = max(1, decision.framesPerSecond)
            shouldAnimateFrames = true
            animationTimeInterval = 1.0 / Double(fps)
            updateFrameTimer(fps: fps)
            renderMetalFrame()
        } else {
            releaseVideoFeed()
            shouldAnimateFrames = false
            animationTimeInterval = 3600.0
            updateFrameTimer(fps: nil)

            if let filename = assignment?.snapshotFilename,
               let image = loadCGImage(at: store.snapshotURL(for: filename)) {
                snapshotImageLayer.contents = image
                snapshotImageLayer.frame = bounds
                snapshotImageLayer.isHidden = false
                metalView.isHidden = true
            } else {
                snapshotImageLayer.contents = nil
                snapshotImageLayer.isHidden = true
                metalView.isHidden = false
                prepareStaticFallbackTextureIfNeeded(state: state)
                renderMetalFrame()
            }
        }
    }

    private func resolveDisplayAssignment(in state: LockScreenState) -> LockScreenDisplayAssignment? {
        if bounds.width > 1 && bounds.height > 1 {
            let sizeMatches = state.displays.filter { assignment in
                guard let w = assignment.pointWidth, let h = assignment.pointHeight else { return false }
                return abs(CGFloat(w) - bounds.width) <= 2.0 && abs(CGFloat(h) - bounds.height) <= 2.0
            }
            if sizeMatches.count == 1 {
                return sizeMatches[0]
            }
            if sizeMatches.count > 1 {
                if let screen = window?.screen,
                   let uuid = DisplayUUID.uuidString(for: screen),
                   let exact = sizeMatches.first(where: { $0.displayUUID == uuid }) {
                    return exact
                }
                return sizeMatches.first(where: \.isMain) ?? sizeMatches.first
            }
        }

        if let screen = window?.screen,
           let uuid = DisplayUUID.uuidString(for: screen),
           let byUUID = state.displays.first(where: { $0.displayUUID == uuid }) {
            return byUUID
        }
        return state.displays.first(where: \.isMain) ?? state.displays.first
    }

    private func updateFrameTimer(fps: Int?) {
        frameTimer?.invalidate()
        frameTimer = nil
        guard isRunning, let fps, fps > 0 else { return }
        let timer = Timer(timeInterval: 1.0 / Double(fps), repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isRunning, self.shouldAnimateFrames else { return }
                self.renderMetalFrame()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        frameTimer = timer
    }

    private func acquireVideoFeed(url: URL, crossfadeEnabled: Bool, device: MTLDevice) {
        let standardized = url.standardizedFileURL
        if activeFeedURL == standardized && activeFeedCrossfade == crossfadeEnabled && activeVideoFeed != nil {
            return
        }
        releaseVideoFeed()
        activeVideoFeed = SaverVideoFeedRegistry.shared.acquire(
            url: standardized,
            crossfadeEnabled: crossfadeEnabled,
            device: device
        )
        if activeVideoFeed != nil {
            activeFeedURL = standardized
            activeFeedCrossfade = crossfadeEnabled
        }
    }

    private func releaseVideoFeed() {
        if let activeFeedURL {
            SaverVideoFeedRegistry.shared.release(url: activeFeedURL, crossfadeEnabled: activeFeedCrossfade)
        }
        activeVideoFeed = nil
        activeFeedURL = nil
    }

    private func prepareStaticFallbackTextureIfNeeded(state: LockScreenState) {
        guard staticFallbackTexture == nil,
              let metalContext,
              let clipURL = store.clipURL(for: state) else {
            return
        }
        let snapshotRenderer = OffscreenSnapshotRenderer(context: metalContext)
        if let loaded = snapshotRenderer.loadSnapshotTexture(from: clipURL) {
            staticFallbackTexture = loaded.texture
            staticFallbackVideoSize = loaded.size
        }
    }

    private func renderMetalFrame() {
        guard let metalContext,
              let metalLayer = metalView.metalLayer,
              let drawable = metalLayer.nextDrawable(),
              let commandBuffer = metalContext.commandQueue.makeCommandBuffer() else {
            return
        }

        let state = currentState ?? LockScreenState()
        let viewportPoints = bounds.size
        guard viewportPoints.width > 0, viewportPoints.height > 0 else { return }

        let videoTex: MTLTexture?
        let cfTex: MTLTexture?
        let cfAlpha: Float
        let videoSize: CGSize

        if let activeVideoFeed {
            switch resolvedRole {
            case .main:
                videoTex = activeVideoFeed.currentTexture()
                (cfTex, cfAlpha) = activeVideoFeed.crossfadeState()
            case .ambient:
                videoTex = activeVideoFeed.cachedTexture
                cfTex = nil
                cfAlpha = 0
            }
            videoSize = activeVideoFeed.videoSize
        } else {
            videoTex = staticFallbackTexture
            cfTex = nil
            cfAlpha = 0
            videoSize = staticFallbackVideoSize ?? viewportPoints
        }

        let params = ASCIIFrameRenderParams(
            role: resolvedRole,
            viewportPoints: viewportPoints,
            videoSize: videoSize,
            targetCols: resolvedCols,
            edgeThreshold: state.edgeThreshold,
            contrastBoost: state.contrastBoost,
            ambientIntensity: state.ambientIntensity,
            ambientMode: state.ambientMode,
            renderTheme: state.renderTheme,
            colorAdjustment: state.colorAdjustment,
            ambientProfile: state.ambientProfile,
            inheritedDirection: resolvedInheritedDirection,
            time: Float(CACurrentMediaTime() - startTime),
            videoTexture: videoTex,
            crossfadeTexture: cfTex,
            crossfadeAlpha: cfAlpha
        )

        guard ASCIIFrameEncoder.encode(
            context: metalContext,
            commandBuffer: commandBuffer,
            targetTexture: drawable.texture,
            params: params
        ) else {
            return
        }

        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    private func loadCGImage(at url: URL) -> CGImage? {
        guard FileManager.default.isReadableFile(atPath: url.path),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    // MARK: - Observers & Teardown

    private func registerObservers() {
        if powerSourceRunLoopSource == nil {
            let context = Unmanaged.passUnretained(self).toOpaque()
            if let source = IOPSNotificationCreateRunLoopSource({ context in
                guard let context else { return }
                MainActor.assumeIsolated {
                    let view = Unmanaged<AuradriftScreenSaverView>.fromOpaque(context).takeUnretainedValue()
                    if view.isRunning {
                        view.applyConfigurationAndRender()
                    }
                }
            }, context)?.takeRetainedValue() {
                CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
                powerSourceRunLoopSource = source
            }
        }

        if lowPowerObserver == nil {
            lowPowerObserver = NotificationCenter.default.addObserver(
                forName: .NSProcessInfoPowerStateDidChange,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.isRunning else { return }
                    self.applyConfigurationAndRender()
                }
            }
        }

        if stateChangeObserver == nil {
            stateChangeObserver = DistributedNotificationCenter.default().addObserver(
                forName: .auradriftLockScreenStateDidChange,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.isRunning else { return }
                    self.applyConfigurationAndRender()
                }
            }
        }
    }

    private func teardown() {
        shouldAnimateFrames = false
        updateFrameTimer(fps: nil)
        releaseVideoFeed()
        staticFallbackTexture = nil
        staticFallbackVideoSize = nil
        snapshotImageLayer.contents = nil

        if let source = powerSourceRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            powerSourceRunLoopSource = nil
        }
        if let lowPowerObserver {
            NotificationCenter.default.removeObserver(lowPowerObserver)
            self.lowPowerObserver = nil
        }
        if let stateChangeObserver {
            DistributedNotificationCenter.default().removeObserver(stateChangeObserver)
            self.stateChangeObserver = nil
        }
    }

    private func readPowerState() -> PowerState {
        let source: PowerSource
        if let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let type = IOPSGetProvidingPowerSourceType(snapshot)?.takeRetainedValue() as String? {
            source = (type == kIOPSBatteryPowerValue) ? .battery : .ac
        } else {
            source = .ac
        }
        return PowerState(
            source: source,
            isLowPowerModeEnabled: ProcessInfo.processInfo.isLowPowerModeEnabled,
            isScreenLocked: true
        )
    }

    // MARK: - Configure Sheet

    private func buildConfigureSheet() -> NSWindow {
        let sheet = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 150),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 380, height: 150))

        let title = NSTextField(labelWithString: "Auradrift Lock Screen")
        title.font = .boldSystemFont(ofSize: 14)
        title.frame = NSRect(x: 20, y: 108, width: 340, height: 20)
        content.addSubview(title)

        let body = NSTextField(wrappingLabelWithString: "All Lock Screen settings (clip, ASCII density, colors, ambient mode, and AC/battery behavior) are configured directly from the Auradrift menu-bar app.")
        body.font = .systemFont(ofSize: 12)
        body.textColor = .secondaryLabelColor
        body.frame = NSRect(x: 20, y: 56, width: 340, height: 44)
        content.addSubview(body)

        let openAppButton = NSButton(title: "Open Auradrift", target: self, action: #selector(openAuradriftApp))
        openAppButton.bezelStyle = .rounded
        openAppButton.frame = NSRect(x: 152, y: 16, width: 126, height: 28)
        content.addSubview(openAppButton)

        let closeButton = NSButton(title: "Close", target: self, action: #selector(closeConfigureSheet))
        closeButton.bezelStyle = .rounded
        closeButton.keyEquivalent = "\r"
        closeButton.frame = NSRect(x: 284, y: 16, width: 76, height: 28)
        content.addSubview(closeButton)

        sheet.contentView = content
        return sheet
    }

    @objc private func openAuradriftApp() {
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "dev.blankde.auradrift") {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: appURL, configuration: config)
        }
        closeConfigureSheet()
    }

    @objc private func closeConfigureSheet() {
        guard let sheet = configureSheetWindow else { return }
        sheet.sheetParent?.endSheet(sheet)
        sheet.orderOut(nil)
    }
}
