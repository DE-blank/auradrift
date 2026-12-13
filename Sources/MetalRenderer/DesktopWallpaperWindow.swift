import AppKit
import CoreGraphics
import Foundation
import QuartzCore

/// Backing view hosting a `CAMetalLayer` synchronized with screen scale and bounds.
public final class MetalHostView: NSView {
    public var metalLayer: CAMetalLayer? {
        layer as? CAMetalLayer
    }

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func makeBackingLayer() -> CALayer {
        let metalLayer = CAMetalLayer()
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.framebufferOnly = true
        metalLayer.displaySyncEnabled = true
        metalLayer.presentsWithTransaction = false
        return metalLayer
    }

    public override func layout() {
        super.layout()
        syncLayerScale()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncLayerScale()
    }

    public func syncLayerScale() {
        guard let metalLayer else { return }
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        metalLayer.contentsScale = scale
        let pixelWidth = max(1.0, bounds.width * scale)
        let pixelHeight = max(1.0, bounds.height * scale)
        metalLayer.drawableSize = CGSize(width: pixelWidth, height: pixelHeight)
    }
}

/// Borderless, click-through desktop-level `NSWindow` for one `NSScreen`,
/// observing `NSWindow.didChangeOcclusionStateNotification` for zero-polling occlusion detection.
@MainActor
public final class DesktopWallpaperWindow {
    public let window: NSWindow
    public let metalView: MetalHostView
    public private(set) var screen: NSScreen

    private var occlusionObserver: NSObjectProtocol?
    private let onOcclusionChange: (Bool) -> Void

    public var isVisibleOnScreen: Bool {
        window.occlusionState.contains(.visible)
    }

    public init(screen: NSScreen, onOcclusionChange: @escaping (Bool) -> Void) {
        self.screen = screen
        self.onOcclusionChange = onOcclusionChange

        let frame = screen.frame
        let window = NSWindow(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.setFrame(frame, display: false)
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.ignoresMouseEvents = true
        window.isOpaque = true
        window.backgroundColor = .black
        window.hasShadow = false
        window.isReleasedWhenClosed = false

        let view = MetalHostView(frame: NSRect(origin: .zero, size: frame.size))
        view.autoresizingMask = [.width, .height]
        window.contentView = view

        self.window = window
        self.metalView = view

        self.occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let visible = self.window.occlusionState.contains(.visible)
                print("[OcclusionSpike] visible=\(visible)")
                self.onOcclusionChange(visible)
            }
        }
    }

    public func show() {
        window.orderBack(nil)
        metalView.syncLayerScale()
        let visible = isVisibleOnScreen
        print("[OcclusionSpike] initial visible=\(visible)")
        onOcclusionChange(visible)
    }

    public func update(for screen: NSScreen) {
        self.screen = screen
        let frame = screen.frame
        if window.frame != frame {
            window.setFrame(frame, display: false)
        }
        metalView.syncLayerScale()
    }

    public func close() {
        if let occlusionObserver {
            NotificationCenter.default.removeObserver(occlusionObserver)
            self.occlusionObserver = nil
        }
        window.orderOut(nil)
        window.close()
    }

    deinit {
        if let occlusionObserver {
            NotificationCenter.default.removeObserver(occlusionObserver)
        }
    }
}
