import AppKit
import Foundation

import ClipAnalysis
import DisplayTopology
import MetalRenderer

struct CLIConfig {
    var clipURL: URL?
    var cols: Int = 560
    var fps: Int = 20
    var edgeThreshold: Float = 0.18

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
    private var hotplugDebouncer: HotplugDebouncer?
    private let overrideStore = InMemoryMainOverrideStore()
    private var ambientProfile: AmbientProfile?
    private var colMenuItems: [Int: NSMenuItem] = [:]
    private var pauseMenuItem: NSMenuItem?

    init(config: CLIConfig) {
        self.config = config
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let renderer = try MultiDisplayRenderer(
                clipURL: config.clipURL,
                targetCols: config.cols,
                targetFPS: config.fps,
                edgeThreshold: config.edgeThreshold
            )
            self.renderer = renderer
        } catch {
            fputs("[WallpaperApp] Failed to start renderer: \(error)\n", stderr)
            NSApp.terminate(nil)
            return
        }

        setupStatusBar()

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

        if let clipURL = config.clipURL {
            Task {
                let profile = await ClipProfileLoader.loadProfile(from: clipURL)
                await MainActor.run {
                    self.ambientProfile = profile
                    self.refreshTopology()
                }
            }
        }

        print("[WallpaperApp] Running on \(NSScreen.screens.count) display(s) (cols=\(config.cols), fps=\(config.fps), edge=\(config.edgeThreshold))")
        if let clip = config.clipURL {
            print("[WallpaperApp] Loaded clip: \(clip.path)")
        } else {
            print("[WallpaperApp] No --clip supplied, rendering procedural fallback.")
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        renderer?.stop()
    }

    private func refreshTopology() {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }

        let descriptors = ScreenDescriptorFactory.descriptors(from: screens)
        let screenMap = ScreenDescriptorFactory.screenMap(from: screens)
        let primaryID = descriptors.first?.id
        let fingerprintSet = Set(descriptors.map(\.fingerprint))
        let override = overrideStore.override(for: fingerprintSet)
        let topology = TopologyEngine.compute(
            descriptors: descriptors,
            mainOverride: override,
            primaryID: primaryID
        )

        renderer?.updateTopology(topology, screens: screenMap, profile: ambientProfile)
    }

    @objc private func screenParametersChanged() {
        hotplugDebouncer?.receive(ScreenDescriptorFactory.descriptors(from: NSScreen.screens))
    }

    private func setupStatusBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "WP"
        item.button?.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .bold)

        let menu = NSMenu()

        for cols in [240, 320, 420, 560, 720, 960] {
            let entry = NSMenuItem(
                title: "\(cols) Spalten",
                action: #selector(selectCols(_:)),
                keyEquivalent: ""
            )
            entry.target = self
            entry.tag = cols
            entry.state = (renderer?.targetCols == cols) ? .on : .off
            menu.addItem(entry)
            colMenuItems[cols] = entry
        }

        menu.addItem(NSMenuItem.separator())

        let pauseItem = NSMenuItem(
            title: "Pause",
            action: #selector(togglePause(_:)),
            keyEquivalent: "p"
        )
        pauseItem.target = self
        menu.addItem(pauseItem)
        self.pauseMenuItem = pauseItem

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(
            title: "Quit",
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        self.statusItem = item
    }

    @objc private func selectCols(_ sender: NSMenuItem) {
        let newCols = sender.tag
        renderer?.targetCols = newCols
        for (cols, menuItem) in colMenuItems {
            menuItem.state = (cols == newCols) ? .on : .off
        }
    }

    @objc private func togglePause(_ sender: NSMenuItem) {
        guard let renderer else { return }
        renderer.isManuallyPaused.toggle()
        sender.title = renderer.isManuallyPaused ? "Resume" : "Pause"
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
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
