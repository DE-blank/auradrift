import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

import AudioReactivity
import ClipAnalysis
import DisplayTopology
import MetalRenderer
import PowerGuard

@MainActor
final class WallpaperViewModel: ObservableObject {
    static let supportedExtensions: Set<String> = [
        "mp4", "mov", "png", "jpg", "jpeg", "webp", "tiff", "heic"
    ]

    @Published var clipURL: URL?
    @Published var recentClipURLs: [URL]
    @Published var libraryFolderURL: URL?
    @Published var folderClipURLs: [URL]
    @Published var topology: DisplayTopology?
    @Published var powerState: PowerState
    @Published var ambientProfile: AmbientProfile?

    var resolvedThemeLabel: String {
        RenderTheme.resolve(preferred: renderTheme, profile: ambientProfile) == .light ? "Light" : "Dark"
    }

    var resolvedAmbientModeLabel: String {
        AmbientMode.resolve(preferred: ambientMode, profile: ambientProfile) == .mirrorWarp ? "Mirror-Warp" : "Nebula"
    }

    var isNebulaModeActive: Bool {
        AmbientMode.resolve(preferred: ambientMode, profile: ambientProfile) == .nebula
    }
    @Published var displayDecisions: [DisplayID: PowerGuardDecision] = [:]
    @Published var targetCols: Double
    @Published var outlineStrength: Double
    @Published var ambientIntensity: Double
    @Published var ambientMode: AmbientMode
    @Published var renderTheme: RenderTheme
    @Published var crossfadeEnabled: Bool
    @Published var audioReactivityEnabled: Bool
    @Published var audioFPSBoostMode: AudioFPSBoostMode
    @Published var audioTapStatus: SystemAudioTap.Status
    @Published var isAudioPlaying: Bool = false
    @Published var effectiveFPSConfig: AudioFPSPolicy.EffectiveFPS
    @Published var maxPopoverHeight: CGFloat = 720
    @Published var scrollContentHeight: CGFloat = 520
    @Published var hueShiftDegrees: Double
    @Published var customBaseColor: ClipAnalysis.RGBColor?
    @Published var customAccentColor: ClipAnalysis.RGBColor?
    @Published var isPaused: Bool = false
    @Published var lockScreenMode: LockScreenMode
    @Published var screenSaverStatus: ScreenSaverInstaller.InstallStatus
    @Published var lockScreenError: String?
    @Published var launchAtLogin: Bool
    @Published var launchAtLoginError: String?
    @Published var clipError: String?
    @Published var isDropTargeted: Bool = false
    @Published var isGalleryDropTargeted: Bool = false

    var onSelectClip: ((URL?) -> Void)?
    var onSelectFolder: ((URL) -> Void)?
    var onOpenGallery: (() -> Void)?
    var onRemoveRecentClip: ((URL) -> Void)?
    var onSelectMainDisplay: ((DisplayID) -> Void)?
    var onColsChanged: ((Int) -> Void)?
    var onEdgeThresholdChanged: ((Float) -> Void)?
    var onAmbientIntensityChanged: ((Float) -> Void)?
    var onAmbientModeChanged: ((AmbientMode) -> Void)?
    var onRenderThemeChanged: ((RenderTheme) -> Void)?
    var onCrossfadeChanged: ((Bool) -> Void)?
    var onAudioReactivityChanged: ((Bool) -> Void)?
    var onAudioFPSBoostModeChanged: ((AudioFPSBoostMode) -> Void)?
    var onColorAdjustmentChanged: ((ColorAdjustment) -> Void)?
    var onLockScreenModeChanged: ((LockScreenMode) -> Void)?
    var onInstallScreenSaver: (() -> Void)?
    var onOpenScreenSaverSettings: (() -> Void)?
    var onStartScreenSaverNow: (() -> Void)?
    var onTogglePause: (() -> Void)?
    var onQuit: (() -> Void)?

    init(
        clipURL: URL?,
        recentClipURLs: [URL] = [],
        libraryFolderURL: URL? = nil,
        folderClipURLs: [URL] = [],
        targetCols: Int,
        edgeThreshold: Float,
        ambientIntensity: Float,
        ambientMode: AmbientMode = .auto,
        renderTheme: RenderTheme = .auto,
        crossfadeEnabled: Bool = false,
        colorAdjustment: ColorAdjustment = .identity,
        lockScreenMode: LockScreenMode = .off,
        audioReactivityEnabled: Bool = false,
        audioFPSBoostMode: AudioFPSBoostMode = .autoAC,
        audioTapStatus: SystemAudioTap.Status = .inactive,
        effectiveFPSConfig: AudioFPSPolicy.EffectiveFPS = AudioFPSPolicy.EffectiveFPS(acFPS: 20, batteryFPS: 12, isBoostedOnAC: false, isBoostedOnBattery: false),
        screenSaverStatus: ScreenSaverInstaller.InstallStatus = .notInstalled,
        powerState: PowerState
    ) {
        self.clipURL = clipURL
        self.recentClipURLs = recentClipURLs
        self.libraryFolderURL = libraryFolderURL
        self.folderClipURLs = folderClipURLs
        self.targetCols = Double(targetCols)
        self.outlineStrength = Self.strength(fromEdgeThreshold: edgeThreshold)
        self.ambientIntensity = Double(ambientIntensity)
        self.ambientMode = ambientMode
        self.renderTheme = renderTheme
        self.crossfadeEnabled = crossfadeEnabled
        self.audioReactivityEnabled = audioReactivityEnabled
        self.audioFPSBoostMode = audioFPSBoostMode
        self.audioTapStatus = audioTapStatus
        self.effectiveFPSConfig = effectiveFPSConfig
        self.hueShiftDegrees = Double(colorAdjustment.hueShiftDegrees)
        self.customBaseColor = colorAdjustment.customBaseColor
        self.customAccentColor = colorAdjustment.customAccentColor
        self.lockScreenMode = lockScreenMode
        self.screenSaverStatus = screenSaverStatus
        self.powerState = powerState
        self.launchAtLogin = (SMAppService.mainApp.status == .enabled)
    }

    var currentColorAdjustment: ColorAdjustment {
        ColorAdjustment(
            hueShiftDegrees: Float(hueShiftDegrees),
            customBaseColor: customBaseColor,
            customAccentColor: customAccentColor
        )
    }

    /// Dominant accent hue (`0...1`) extracted from the active clip, used to anchor
    /// the center (`0°`) of the visual Hue Shift gradient bar.
    var dominantAccentHue: Double {
        let reference = ambientProfile?.accents.first ?? ambientProfile?.baseColor ?? ClipAnalysis.RGBColor(r: 0.25, g: 0.72, b: 0.85)
        return ColorAdjustment.dominantHue(of: reference)
    }

    var effectiveBaseSwiftUIColor: Color {
        let fallback = ambientProfile?.baseColor ?? ClipAnalysis.RGBColor(r: 0.06, g: 0.10, b: 0.18)
        let resolved = currentColorAdjustment.resolveBase(defaultColor: fallback)
        return Color(red: Double(resolved.r), green: Double(resolved.g), blue: Double(resolved.b))
    }

    var effectiveAccentSwiftUIColor: Color {
        let fallback = ambientProfile?.accents.first ?? ambientProfile?.baseColor ?? ClipAnalysis.RGBColor(r: 0.25, g: 0.72, b: 0.85)
        let resolved = currentColorAdjustment.resolveAccent(defaultColor: fallback)
        return Color(red: Double(resolved.r), green: Double(resolved.g), blue: Double(resolved.b))
    }

    func updateHueShift(_ degrees: Double) {
        let clamped = min(max(degrees, -180.0), 180.0)
        hueShiftDegrees = clamped
        onColorAdjustmentChanged?(currentColorAdjustment)
    }

    func updateCustomBaseColor(_ color: Color) {
        guard let rgb = Self.rgbColor(from: color) else { return }
        customBaseColor = rgb
        onColorAdjustmentChanged?(currentColorAdjustment)
    }

    func updateCustomAccentColor(_ color: Color) {
        guard let rgb = Self.rgbColor(from: color) else { return }
        customAccentColor = rgb
        onColorAdjustmentChanged?(currentColorAdjustment)
    }

    func resetColorAdjustment() {
        hueShiftDegrees = 0
        customBaseColor = nil
        customAccentColor = nil
        onColorAdjustmentChanged?(.identity)
    }

    private static func rgbColor(from color: Color) -> ClipAnalysis.RGBColor? {
        let nsColor = NSColor(color)
        guard let srgb = nsColor.usingColorSpace(.sRGB) else { return nil }
        return ClipAnalysis.RGBColor(
            r: Float(srgb.redComponent),
            g: Float(srgb.greenComponent),
            b: Float(srgb.blueComponent)
        )
    }

    var allLibraryClips: [URL] {
        var seen: Set<URL> = []
        var result: [URL] = []
        for url in folderClipURLs + recentClipURLs {
            let key = url.standardizedFileURL
            if seen.insert(key).inserted {
                result.append(key)
            }
        }
        return result
    }

    static func isImageURL(_ url: URL) -> Bool {
        ["png", "jpg", "jpeg", "webp", "tiff", "heic"].contains(url.pathExtension.lowercased())
    }

    static func handleDrop(providers: [NSItemProvider], onURL: @escaping @MainActor (URL) -> Void) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
            guard let data,
                  let url = URL(dataRepresentation: data, relativeTo: nil) else {
                return
            }
            Task { @MainActor in
                onURL(url)
            }
        }
        return true
    }

    static func edgeThreshold(fromStrength strength: Double) -> Float {
        let clamped = min(max(strength, 0.0), 1.0)
        return Float(0.45 - clamped * 0.39)
    }

    static func strength(fromEdgeThreshold threshold: Float) -> Double {
        let raw = (0.45 - Double(threshold)) / 0.39
        return min(max(raw, 0.0), 1.0)
    }

    func updateColsFromSlider(_ value: Double) {
        let rounded = Int((value / 20.0).rounded() * 20.0)
        onColsChanged?(max(120, min(1600, rounded)))
    }

    func updateOutlineStrengthFromSlider(_ value: Double) {
        onEdgeThresholdChanged?(Self.edgeThreshold(fromStrength: value))
    }

    func updateAmbientIntensityFromSlider(_ value: Double) {
        onAmbientIntensityChanged?(Float(min(max(value, 0.0), 1.5)))
    }

    func handleDroppedFile(_ url: URL) {
        let resolvedURL = url.standardizedFileURL
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: resolvedURL.path, isDirectory: &isDir), isDir.boolValue {
            clipError = nil
            onSelectFolder?(resolvedURL)
            return
        }

        let ext = resolvedURL.pathExtension.lowercased()
        guard Self.supportedExtensions.contains(ext) else {
            clipError = "Unsupported format: .\(ext.isEmpty ? "?" : ext)"
            return
        }
        clipError = nil
        onSelectClip?(resolvedURL)
    }

    func openFolderPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Choose wallpaper folder"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            clipError = nil
            onSelectFolder?(url.standardizedFileURL)
        }
    }

    func openClipPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            .mpeg4Movie,
            .quickTimeMovie,
            .png,
            .jpeg,
            .webP,
            .tiff,
            .heic
        ]
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            clipError = nil
            onSelectClip?(url)
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
            launchAtLoginError = nil
        } catch {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
            launchAtLoginError = "Only available in .app bundle (\(error.localizedDescription))"
        }
    }

    var powerStatusText: String {
        if powerState.isScreenLocked {
            return "Inactive • 0 FPS"
        }
        if powerState.isLowPowerModeEnabled {
            return "Low Power Mode • 0 FPS"
        }
        switch powerState.source {
        case .ac:
            let suffix = effectiveFPSConfig.isBoostedOnAC ? " (Audio)" : ""
            return "AC Power • \(effectiveFPSConfig.acFPS) FPS\(suffix)"
        case .battery:
            let suffix = effectiveFPSConfig.isBoostedOnBattery ? " (Audio)" : ""
            return "Battery • \(effectiveFPSConfig.batteryFPS) FPS\(suffix)"
        }
    }

    var audioStatusBadge: String {
        guard audioReactivityEnabled else { return "Off" }
        guard isNebulaModeActive else { return "Nebula only" }
        switch audioTapStatus {
        case .running:
            return isAudioPlaying ? "Active" : "Listening"
        case .permissionDenied:
            return "Permission Needed"
        case .unavailable:
            return "Unavailable"
        case .inactive:
            return "Standby"
        }
    }

    var powerStatusColor: Color {
        if powerState.isScreenLocked || powerState.isLowPowerModeEnabled {
            return .orange
        }
        return powerState.source == .ac ? .green : .yellow
    }
}

private struct ScrollContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct MenuBarPopoverView: View {
    @ObservedObject var viewModel: WallpaperViewModel
    @ObservedObject var thumbnailCache: ClipThumbnailCache

    private var maxScrollAreaHeight: CGFloat {
        // Reserve vertical space for pinned header, footer, dividers, and outer padding
        max(220, viewModel.maxPopoverHeight - 108)
    }

    private var needsScrolling: Bool {
        viewModel.scrollContentHeight > maxScrollAreaHeight + 2
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerSection
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 10)

            if needsScrolling {
                Divider()
            }

            ScrollView(.vertical, showsIndicators: needsScrolling) {
                VStack(alignment: .leading, spacing: 10) {
                    clipSection
                    topologySection
                    slidersSection
                    lockScreenSection
                }
                .padding(.horizontal, 14)
                .padding(.vertical, needsScrolling ? 10 : 2)
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(key: ScrollContentHeightKey.self, value: proxy.size.height)
                    }
                )
            }
            .frame(height: min(max(viewModel.scrollContentHeight, 220), maxScrollAreaHeight))
            .onPreferenceChange(ScrollContentHeightKey.self) { measured in
                if abs(measured - viewModel.scrollContentHeight) > 1 {
                    viewModel.scrollContentHeight = measured
                }
            }

            if needsScrolling {
                Divider()
            }

            footerSection
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .padding(.bottom, 12)
        }
        .frame(width: 342)
    }

    private var headerSection: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Auradrift")
                    .font(.headline)
                HStack(spacing: 5) {
                    Circle()
                        .fill(viewModel.powerStatusColor)
                        .frame(width: 7, height: 7)
                    Text(viewModel.powerStatusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button {
                viewModel.onTogglePause?()
            } label: {
                Label(
                    viewModel.isPaused ? "Resume" : "Pause",
                    systemImage: viewModel.isPaused ? "play.fill" : "pause.fill"
                )
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private var clipSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    viewModel.onOpenGallery?()
                } label: {
                    heroThumbnail
                }
                .buttonStyle(.plain)
                .help("Open Clip Gallery")

                VStack(alignment: .leading, spacing: 3) {
                    Text(viewModel.clipURL?.deletingPathExtension().lastPathComponent ?? "Procedural Default")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if let folder = viewModel.libraryFolderURL {
                        Text("\(folder.lastPathComponent) • \(viewModel.allLibraryClips.count) clips")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text("\(viewModel.allLibraryClips.count) clips • Drop file or folder")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    HStack(spacing: 6) {
                        Button("Gallery…") {
                            viewModel.onOpenGallery?()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button("Folder…") {
                            viewModel.openFolderPanel()
                        }
                        .controlSize(.small)

                        Button("Default") {
                            viewModel.clipError = nil
                            viewModel.onSelectClip?(nil)
                        }
                        .controlSize(.small)
                        .disabled(viewModel.clipURL == nil)
                    }
                    .padding(.top, 2)
                }
                Spacer(minLength: 0)
            }

            if let clipError = viewModel.clipError {
                Text(clipError)
                    .font(.caption2)
                    .foregroundStyle(.red)
            }

            if !viewModel.recentClipURLs.isEmpty {
                recentClipsList
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(viewModel.isDropTargeted ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(
                    viewModel.isDropTargeted ? Color.accentColor : Color.primary.opacity(0.10),
                    style: StrokeStyle(lineWidth: 1, dash: viewModel.isDropTargeted ? [4, 3] : [])
                )
        )
        .onDrop(of: [.fileURL], isTargeted: $viewModel.isDropTargeted) { providers in
            WallpaperViewModel.handleDrop(providers: providers) { url in
                viewModel.handleDroppedFile(url)
            }
        }
    }

    @ViewBuilder
    private var heroThumbnail: some View {
        let thumb = viewModel.clipURL.flatMap { thumbnailCache.thumbnail(for: $0) }
        Group {
            if let thumb {
                Image(nsImage: thumb)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color.primary.opacity(0.09)
                    Image(systemName: viewModel.clipURL == nil ? "sparkles" : "film")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 96, height: 54)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(Color.primary.opacity(0.15), lineWidth: 1)
        )
    }

    private var recentClipsList: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Recent")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)

            if viewModel.recentClipURLs.count <= 3 {
                recentClipRows()
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    recentClipRows()
                }
                .frame(height: 88)
            }
        }
    }

    @ViewBuilder
    private func recentClipRows() -> some View {
        VStack(spacing: 4) {
            ForEach(viewModel.recentClipURLs, id: \.self) { url in
                let isActive = url.standardizedFileURL == viewModel.clipURL?.standardizedFileURL
                HStack(spacing: 6) {
                    Button {
                        viewModel.clipError = nil
                        viewModel.onSelectClip?(url)
                    } label: {
                        HStack(spacing: 6) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(Color.primary.opacity(0.08))
                                if let thumb = thumbnailCache.thumbnail(for: url) {
                                    Image(nsImage: thumb)
                                        .resizable()
                                        .aspectRatio(contentMode: .fill)
                                } else {
                                    Image(systemName: WallpaperViewModel.isImageURL(url) ? "photo" : "film")
                                        .font(.caption2)
                                        .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
                                }
                            }
                            .frame(width: 32, height: 18)
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                            Text(url.lastPathComponent)
                                .font(.caption)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            if isActive {
                                Image(systemName: "checkmark")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        viewModel.onRemoveRecentClip?(url)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(3)
                    }
                    .buttonStyle(.plain)
                    .help("Remove from recents")
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isActive ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.04))
                )
            }
        }
    }

    private var topologySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Displays (click to set main)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if let count = viewModel.topology?.displays.count {
                    Text("\(count) active")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            DisplayTopologyMapView(
                topology: viewModel.topology,
                decisions: viewModel.displayDecisions,
                onSelectMain: { id in
                    viewModel.onSelectMainDisplay?(id)
                }
            )
            .frame(height: 92)
            .padding(6)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.primary.opacity(0.05))
            )
        }
    }

    private var slidersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("ASCII Resolution")
                        .font(.caption)
                    Spacer()
                    Text("\(Int(viewModel.targetCols.rounded())) cols")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(value: $viewModel.targetCols, in: 120...1600, step: 20)
                    .onChange(of: viewModel.targetCols) { _, newValue in
                        viewModel.updateColsFromSlider(newValue)
                    }
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("Outline Strength")
                        .font(.caption)
                    Spacer()
                    Text("\(Int((viewModel.outlineStrength * 100).rounded())) %")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(value: $viewModel.outlineStrength, in: 0...1)
                    .onChange(of: viewModel.outlineStrength) { _, newValue in
                        viewModel.updateOutlineStrengthFromSlider(newValue)
                    }
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("Ambient Intensity")
                        .font(.caption)
                    Spacer()
                    Text("\(Int((viewModel.ambientIntensity * 100).rounded())) %")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(value: $viewModel.ambientIntensity, in: 0...1.5)
                    .onChange(of: viewModel.ambientIntensity) { _, newValue in
                        viewModel.updateAmbientIntensityFromSlider(newValue)
                    }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("Color Shift")
                        .font(.caption)
                    Spacer()
                    let deg = Int(viewModel.hueShiftDegrees.rounded())
                    Text(deg == 0 ? "Original" : (deg > 0 ? "+\(deg)°" : "\(deg)°"))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    if !viewModel.currentColorAdjustment.isIdentity {
                        Button {
                            viewModel.resetColorAdjustment()
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.caption2.weight(.semibold))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Reset color & palette to clip defaults")
                    }
                }

                HueShiftSliderView(
                    baseHue: viewModel.dominantAccentHue,
                    degrees: Binding(
                        get: { viewModel.hueShiftDegrees },
                        set: { viewModel.updateHueShift($0) }
                    )
                )

                HStack(spacing: 12) {
                    ColorPicker(
                        "Base",
                        selection: Binding(
                            get: { viewModel.effectiveBaseSwiftUIColor },
                            set: { viewModel.updateCustomBaseColor($0) }
                        ),
                        supportsOpacity: false
                    )
                    .font(.caption2)

                    ColorPicker(
                        "Accent",
                        selection: Binding(
                            get: { viewModel.effectiveAccentSwiftUIColor },
                            set: { viewModel.updateCustomAccentColor($0) }
                        ),
                        supportsOpacity: false
                    )
                    .font(.caption2)

                    Spacer()
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Appearance (Light / Dark)")
                        .font(.caption)
                    Spacer()
                    if viewModel.renderTheme == .auto {
                        Text("Active: \(viewModel.resolvedThemeLabel)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Picker("Appearance", selection: $viewModel.renderTheme) {
                    Text("Auto").tag(RenderTheme.auto)
                    Text("Dark").tag(RenderTheme.dark)
                    Text("Light").tag(RenderTheme.light)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .onChange(of: viewModel.renderTheme) { _, newTheme in
                    viewModel.onRenderThemeChanged?(newTheme)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Ambient Mode")
                        .font(.caption)
                    Spacer()
                    if viewModel.ambientMode == .auto {
                        Text("Active: \(viewModel.resolvedAmbientModeLabel)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Picker("Ambient Mode", selection: $viewModel.ambientMode) {
                    Text("Auto").tag(AmbientMode.auto)
                    Text("Nebula").tag(AmbientMode.nebula)
                    Text("Mirror-Warp").tag(AmbientMode.mirrorWarp)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .onChange(of: viewModel.ambientMode) { _, newMode in
                    viewModel.onAmbientModeChanged?(newMode)
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Toggle("Audio-Reactive Nebula", isOn: $viewModel.audioReactivityEnabled)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                        .onChange(of: viewModel.audioReactivityEnabled) { _, enabled in
                            viewModel.onAudioReactivityChanged?(enabled)
                        }
                    Spacer()
                    if viewModel.audioReactivityEnabled {
                        Text(viewModel.audioStatusBadge)
                            .font(.caption2)
                            .foregroundStyle(viewModel.audioTapStatus == .permissionDenied ? .orange : .secondary)
                    }
                }

                if viewModel.audioReactivityEnabled {
                    HStack(spacing: 6) {
                        Text("Audio FPS Boost")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Picker("Audio FPS Boost", selection: $viewModel.audioFPSBoostMode) {
                            Text("Auto AC").tag(AudioFPSBoostMode.autoAC)
                            Text("Always").tag(AudioFPSBoostMode.alwaysOn)
                            Text("Off").tag(AudioFPSBoostMode.off)
                        }
                        .pickerStyle(.segmented)
                        .controlSize(.mini)
                        .labelsHidden()
                        .frame(width: 175)
                        .onChange(of: viewModel.audioFPSBoostMode) { _, newMode in
                            viewModel.onAudioFPSBoostModeChanged?(newMode)
                        }
                    }

                    if !viewModel.isNebulaModeActive {
                        Text("Only active in Nebula mode.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else if viewModel.audioTapStatus == .permissionDenied {
                        Text("Allow System Audio Recording in macOS Privacy & Security.")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if case .unavailable(let reason) = viewModel.audioTapStatus {
                        Text(reason)
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            Toggle("Smooth Loop Crossfade", isOn: $viewModel.crossfadeEnabled)
                .toggleStyle(.checkbox)
                .font(.caption)
                .onChange(of: viewModel.crossfadeEnabled) { _, enabled in
                    viewModel.onCrossfadeChanged?(enabled)
                }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.primary.opacity(0.05))
        )
    }

    private var lockScreenBadgeLabel: String {
        switch viewModel.lockScreenMode {
        case .off: return "Off"
        case .staticOnly: return "Static"
        case .liveOnACStaticOnBattery: return "AC Live"
        case .alwaysLive: return "Live"
        }
    }

    private var lockScreenDescription: String {
        switch viewModel.lockScreenMode {
        case .off:
            return "Uses your original macOS desktop & lock screen wallpaper."
        case .staticOnly:
            return "Static ASCII wallpaper synced to macOS Lock Screen (0% battery)."
        case .liveOnACStaticOnBattery:
            return "Live ASCII on AC (20 fps) · Static fallback on battery & Low Power."
        case .alwaysLive:
            return "Live ASCII on AC (20 fps) & battery (12 fps) · Static in Low Power."
        }
    }

    private var lockScreenSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Lock Screen")
                    .font(.caption.weight(.semibold))
                Spacer()
                Text(lockScreenBadgeLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Picker("Lock Screen", selection: $viewModel.lockScreenMode) {
                Text("Off").tag(LockScreenMode.off)
                Text("Static").tag(LockScreenMode.staticOnly)
                Text("AC Live").tag(LockScreenMode.liveOnACStaticOnBattery)
                Text("Live").tag(LockScreenMode.alwaysLive)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onChange(of: viewModel.lockScreenMode) { _, newMode in
                viewModel.onLockScreenModeChanged?(newMode)
            }

            Text(lockScreenDescription)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if viewModel.lockScreenMode == .liveOnACStaticOnBattery || viewModel.lockScreenMode == .alwaysLive {
                HStack(spacing: 6) {
                    switch viewModel.screenSaverStatus {
                    case .notInstalled:
                        Button("Install Screen Saver…") {
                            viewModel.onInstallScreenSaver?()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    case .outdated:
                        Button("Update Screen Saver") {
                            viewModel.onInstallScreenSaver?()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        Button("Settings…") {
                            viewModel.onOpenScreenSaverSettings?()
                        }
                        .controlSize(.small)
                    case .installed:
                        HStack(spacing: 4) {
                            Circle()
                                .fill(Color.green)
                                .frame(width: 6, height: 6)
                            Text("Installed")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Lock Live") {
                            viewModel.onStartScreenSaverNow?()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        Button("Settings…") {
                            viewModel.onOpenScreenSaverSettings?()
                        }
                        .controlSize(.small)
                    case .unavailableInDevBuild:
                        Text("Build Auradrift.app via scripts/build-app.sh to install Screen Saver")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 2)
            }

            if let lockScreenError = viewModel.lockScreenError {
                Text(lockScreenError)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.primary.opacity(0.05))
        )
    }

    private var footerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle(
                    "Launch at Login",
                    isOn: Binding(
                        get: { viewModel.launchAtLogin },
                        set: { viewModel.setLaunchAtLogin($0) }
                    )
                )
                .toggleStyle(.checkbox)
                .font(.caption)

                Spacer()

                Button("Quit") {
                    viewModel.onQuit?()
                }
                .controlSize(.small)
            }

            if let error = viewModel.launchAtLoginError {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
    }
}

private struct DisplayTopologyMapView: View {
    let topology: DisplayTopology?
    let decisions: [DisplayID: PowerGuardDecision]
    let onSelectMain: (DisplayID) -> Void

    var body: some View {
        GeometryReader { proxy in
            if let topology, !topology.displays.isEmpty {
                let bounds = topology.displays.map(\.descriptor.bounds)
                let minX = bounds.map(\.minX).min() ?? 0
                let minY = bounds.map(\.minY).min() ?? 0
                let maxX = bounds.map(\.maxX).max() ?? 1
                let maxY = bounds.map(\.maxY).max() ?? 1
                let totalW = max(1.0, maxX - minX)
                let totalH = max(1.0, maxY - minY)
                let scale = min((proxy.size.width - 8) / totalW, (proxy.size.height - 8) / totalH)
                let offsetX = (proxy.size.width - totalW * scale) * 0.5
                let offsetY = (proxy.size.height - totalH * scale) * 0.5

                ZStack(alignment: .topLeading) {
                    ForEach(topology.displays, id: \.id) { node in
                        let rect = node.descriptor.bounds
                        let w = max(24, rect.width * scale - 4)
                        let h = max(20, rect.height * scale - 4)
                        let x = offsetX + (rect.minX - minX) * scale + 2
                        let y = offsetY + (rect.minY - minY) * scale + 2
                        let isMain = (node.id == topology.mainDisplayID)
                        let isPaused = decisions[node.id]?.framesPerSecond == 0

                        Button {
                            onSelectMain(node.id)
                        } label: {
                            VStack(spacing: 1) {
                                HStack(spacing: 3) {
                                    Circle()
                                        .fill(isPaused ? Color.orange : Color.green)
                                        .frame(width: 5, height: 5)
                                    Text(isMain ? "MAIN" : "Ambient")
                                        .font(.system(size: 9, weight: isMain ? .bold : .medium))
                                        .lineLimit(1)
                                }
                                Text(formatLabel(node.format))
                                    .font(.system(size: 8))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .frame(width: w, height: h)
                            .background(
                                RoundedRectangle(cornerRadius: 5)
                                    .fill(isMain ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.08))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 5)
                                    .strokeBorder(isMain ? Color.accentColor : Color.primary.opacity(0.25), lineWidth: isMain ? 1.5 : 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .offset(x: x, y: y)
                        .help(node.descriptor.fingerprint.name)
                    }
                }
            } else {
                Text("No displays detected")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func formatLabel(_ format: DisplayFormat) -> String {
        switch format {
        case .macBook16x10: return "16:10"
        case .standard16x9: return "16:9"
        case .portrait9x16: return "9:16"
        case .ultrawide21x9: return "21:9"
        case .superUltrawide32x9: return "32:9"
        case .unknown: return "Display"
        }
    }
}

/// Interactive color-spectrum bar anchored so its center (`0°`) displays the
/// clip's own dominant accent color, and every position left/right shows the
/// exact resulting color after applying that hue shift.
private struct HueShiftSliderView: View {
    let baseHue: Double
    @Binding var degrees: Double

    private var gradientColors: [Color] {
        (0...12).map { step in
            let frac = Double(step) / 12.0
            let shift = (frac - 0.5) // -0.5 ... +0.5 (-180° ... +180°)
            let hue = Self.wrapHue(baseHue + shift)
            return Color(hue: hue, saturation: 0.85, brightness: 0.95)
        }
    }

    private var activeThumbColor: Color {
        let hue = Self.wrapHue(baseHue + degrees / 360.0)
        return Color(hue: hue, saturation: 0.85, brightness: 0.98)
    }

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            let thumbSize: CGFloat = 14
            let usableWidth = max(width - thumbSize, 1)
            let normalized = (degrees + 180.0) / 360.0
            let thumbX = thumbSize * 0.5 + CGFloat(normalized) * usableWidth

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: gradientColors,
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(height: 8)
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.75)
                    )

                // Center notch marking 0° (clip's original color)
                Rectangle()
                    .fill(Color.white.opacity(0.85))
                    .frame(width: 1.5, height: 10)
                    .position(x: width * 0.5, y: 8)

                // Active color thumb
                Circle()
                    .fill(activeThumbColor)
                    .frame(width: thumbSize, height: thumbSize)
                    .overlay(
                        Circle()
                            .strokeBorder(Color.white, lineWidth: 2)
                    )
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    .position(x: thumbX, y: 8)
            }
            .frame(height: 16)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let clampedX = min(max(value.location.x - thumbSize * 0.5, 0), usableWidth)
                        var newDeg = (Double(clampedX / usableWidth) * 360.0) - 180.0
                        // Gentle magnetic snap to 0° (Original)
                        if abs(newDeg) < 4.5 {
                            newDeg = 0
                        }
                        degrees = newDeg
                    }
            )
        }
        .frame(height: 16)
    }

    private static func wrapHue(_ h: Double) -> Double {
        let wrapped = h.truncatingRemainder(dividingBy: 1.0)
        return wrapped < 0 ? wrapped + 1.0 : wrapped
    }
}
