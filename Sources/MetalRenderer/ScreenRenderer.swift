import AppKit
import Foundation
import Metal
import QuartzCore
import simd

import AudioReactivity
import ClipAnalysis
import DisplayTopology
import PowerGuard

/// Renders a single `NSScreen` as either the video-ASCII `.main` view or the
/// procedural flow-field `.ambient` view, driven by the screen's `CADisplayLink`.
@MainActor
public final class ScreenRenderer: NSObject {
    public enum Role {
        case main
        case ambient
    }

    public private(set) var screen: NSScreen
    public let role: Role
    public let context: MetalContext

    /// Only relevant for the `.main` role; `nil` for `.ambient`.
    private var videoFeed: VideoTextureFeed?
    private let onOcclusionChange: ((Bool) -> Void)?

    private var wallpaperWindow: DesktopWallpaperWindow?
    private var displayLink: CADisplayLink?
    private let startTime: CFTimeInterval = CACurrentMediaTime()
    private var isOccluded: Bool = false

    public var powerDecision: PowerGuardDecision {
        didSet {
            if powerDecision != oldValue { updatePlaybackState() }
        }
    }

    public var targetCols: Int {
        didSet {
            if targetCols != oldValue { renderSingleFrame() }
        }
    }

    public var edgeThreshold: Float {
        didSet {
            if edgeThreshold != oldValue { renderSingleFrame() }
        }
    }

    public var contrastBoost: Float = 1.15 {
        didSet {
            if contrastBoost != oldValue { renderSingleFrame() }
        }
    }

    public var ambientIntensity: Float = 1.0 {
        didSet {
            if ambientIntensity != oldValue { renderSingleFrame() }
        }
    }

    public var ambientMode: AmbientMode = .auto {
        didSet {
            if ambientMode != oldValue { renderSingleFrame() }
        }
    }

    public var renderTheme: RenderTheme = .auto {
        didSet {
            if renderTheme != oldValue { renderSingleFrame() }
        }
    }

    public var colorAdjustment: ColorAdjustment = .identity {
        didSet {
            if colorAdjustment != oldValue { renderSingleFrame() }
        }
    }

    /// Used by `.ambient` for the flow field and by `.main` for Ultrawide/9:16 border fill.
    public var ambientProfile: AmbientProfile? {
        didSet {
            if ambientProfile != oldValue { renderSingleFrame() }
        }
    }

    /// Direction of this display relative to the main display; ignored for `.main`.
    public var inheritedDirection: NeighborDirection? {
        didSet {
            if inheritedDirection != oldValue { renderSingleFrame() }
        }
    }

    /// Optional real-time audio cloud state provider (used only in Nebula mode).
    public var audioStateProvider: (() -> (signal: AudioCloudSignal, cloudPhase: Float?))?

    public var targetFPS: Int {
        didSet {
            if targetFPS != oldValue { applyFrameRateRange() }
        }
    }

    public var isManuallyPaused: Bool = false {
        didSet {
            if isManuallyPaused != oldValue { updatePlaybackState() }
        }
    }

    public init(
        screen: NSScreen,
        role: Role,
        context: MetalContext,
        videoFeed: VideoTextureFeed?,
        targetCols: Int,
        targetFPS: Int,
        edgeThreshold: Float,
        onOcclusionChange: ((Bool) -> Void)? = nil
    ) {
        self.screen = screen
        self.role = role
        self.context = context
        self.videoFeed = videoFeed
        self.targetCols = targetCols
        self.targetFPS = max(12, targetFPS)
        self.edgeThreshold = edgeThreshold
        self.onOcclusionChange = onOcclusionChange
        self.powerDecision = PowerGuardDecision(framesPerSecond: max(1, targetFPS), reason: .active)
        super.init()
    }

    deinit {
        displayLink?.invalidate()
    }

    public func start() {
        stop()

        let desktopWindow = DesktopWallpaperWindow(screen: screen) { [weak self] isVisible in
            let occluded = !isVisible
            self?.isOccluded = occluded
            self?.onOcclusionChange?(occluded)
            self?.updatePlaybackState()
        }
        desktopWindow.metalView.metalLayer?.device = context.device
        self.wallpaperWindow = desktopWindow

        desktopWindow.show()
        updatePlaybackState()
        renderSingleFrame()
    }

    public func stop() {
        displayLink?.invalidate()
        displayLink = nil
        if role == .main {
            videoFeed?.pause()
        }
        wallpaperWindow?.close()
        wallpaperWindow = nil
    }

    public func updateScreen(_ newScreen: NSScreen) {
        self.screen = newScreen
        wallpaperWindow?.update(for: newScreen)
        renderSingleFrame()
    }

    public func updateVideoFeed(_ newFeed: VideoTextureFeed?) {
        if role == .main {
            videoFeed?.pause()
        }
        self.videoFeed = newFeed
        updatePlaybackState()
        renderSingleFrame()
    }

    private func applyFrameRateRange() {
        guard let displayLink else { return }
        let effectiveFPS = Float(max(1, min(targetFPS, powerDecision.framesPerSecond)))
        let minFPS = min(Float(12), effectiveFPS)
        displayLink.preferredFrameRateRange = CAFrameRateRange(minimum: minFPS, maximum: effectiveFPS, preferred: effectiveFPS)
    }

    private func updatePlaybackState() {
        if powerDecision.shouldStopDisplayLink {
            displayLink?.invalidate()
            displayLink = nil
            if role == .main { videoFeed?.pause() }
            return
        }

        if isManuallyPaused || isOccluded || powerDecision.isStaticFrame || powerDecision.framesPerSecond <= 0 {
            displayLink?.isPaused = true
            if role == .main { videoFeed?.pause() }
            return
        }

        let wasStopped = (displayLink == nil)
        if displayLink == nil, let wallpaperWindow {
            _ = wallpaperWindow
            let link = screen.displayLink(target: self, selector: #selector(handleDisplayLink(_:)))
            link.add(to: .main, forMode: .common)
            self.displayLink = link
        }

        applyFrameRateRange()
        displayLink?.isPaused = false
        if role == .main { videoFeed?.play() }

        if wasStopped {
            renderSingleFrame()
        }
    }

    @objc private func handleDisplayLink(_ link: CADisplayLink) {
        renderSingleFrame()
    }

    public func renderSingleFrame() {
        guard let wallpaperWindow,
              let metalLayer = wallpaperWindow.metalView.metalLayer,
              let drawable = metalLayer.nextDrawable() else {
            return
        }

        let viewportPoints = wallpaperWindow.window.frame.size
        let videoTex: MTLTexture?
        let cfTex: MTLTexture?
        let cfAlpha: Float
        switch role {
        case .main:
            videoTex = videoFeed?.currentTexture()
            (cfTex, cfAlpha) = videoFeed?.crossfadeState() ?? (nil, 0)
        case .ambient:
            videoTex = videoFeed?.cachedTexture
            cfTex = nil
            cfAlpha = 0
        }

        let now = Float(CACurrentMediaTime() - startTime)
        let audioState = audioStateProvider?()
        let params = ASCIIFrameRenderParams(
            role: role,
            viewportPoints: viewportPoints,
            videoSize: videoFeed?.videoSize ?? viewportPoints,
            targetCols: targetCols,
            edgeThreshold: edgeThreshold,
            contrastBoost: contrastBoost,
            ambientIntensity: ambientIntensity,
            ambientMode: ambientMode,
            renderTheme: renderTheme,
            colorAdjustment: colorAdjustment,
            ambientProfile: ambientProfile,
            inheritedDirection: inheritedDirection,
            time: now,
            videoTexture: videoTex,
            crossfadeTexture: cfTex,
            crossfadeAlpha: cfAlpha,
            audioSignal: audioState?.signal ?? .zero,
            cloudPhase: audioState?.cloudPhase
        )

        guard let commandBuffer = context.commandQueue.makeCommandBuffer(),
              ASCIIFrameEncoder.encode(
                  context: context,
                  commandBuffer: commandBuffer,
                  targetTexture: drawable.texture,
                  params: params
              ) else {
            return
        }

        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}
