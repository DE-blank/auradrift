import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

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
        AmbientMode.resolve(preferred: ambientMode, profile: ambientProfile) == .mirrorWarp ? "Mirror-Warp" : "Nebel"
    }
    @Published var displayDecisions: [DisplayID: PowerGuardDecision] = [:]
    @Published var targetCols: Double
    @Published var outlineStrength: Double
    @Published var ambientIntensity: Double
    @Published var ambientMode: AmbientMode
    @Published var renderTheme: RenderTheme
    @Published var crossfadeEnabled: Bool
    @Published var isPaused: Bool = false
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
        self.powerState = powerState
        self.launchAtLogin = (SMAppService.mainApp.status == .enabled)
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
            clipError = "Nicht unterstütztes Format: .\(ext.isEmpty ? "?" : ext)"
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
        panel.message = "Wallpaper-Ordner wählen"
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
            launchAtLoginError = "Nur im .app-Bundle verfügbar (\(error.localizedDescription))"
        }
    }

    var powerStatusText: String {
        if powerState.isScreenLocked {
            return "Inaktiv • 0 FPS"
        }
        if powerState.isLowPowerModeEnabled {
            return "Stromsparmodus • 0 FPS"
        }
        switch powerState.source {
        case .ac:
            return "Netzteil • 20 FPS"
        case .battery:
            return "Akku • 12 FPS"
        }
    }

    var powerStatusColor: Color {
        if powerState.isScreenLocked || powerState.isLowPowerModeEnabled {
            return .orange
        }
        return powerState.source == .ac ? .green : .yellow
    }
}

struct MenuBarPopoverView: View {
    @ObservedObject var viewModel: WallpaperViewModel
    @ObservedObject var thumbnailCache: ClipThumbnailCache

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection
            clipSection
            topologySection
            slidersSection
            footerSection
        }
        .padding(14)
        .frame(width: 342)
    }

    private var headerSection: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Wallpaper")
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
                    viewModel.isPaused ? "Fortsetzen" : "Pause",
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
                .help("Clip-Galerie öffnen")

                VStack(alignment: .leading, spacing: 3) {
                    Text(viewModel.clipURL?.deletingPathExtension().lastPathComponent ?? "Prozedurales Default-Motiv")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if let folder = viewModel.libraryFolderURL {
                        Text("\(folder.lastPathComponent) • \(viewModel.allLibraryClips.count) Clips")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text("\(viewModel.allLibraryClips.count) Clips • Datei/Ordner droppen")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    HStack(spacing: 6) {
                        Button("Galerie…") {
                            viewModel.onOpenGallery?()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button("Ordner…") {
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
            Text("Zuletzt genutzt")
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
                    .help("Aus Verlauf entfernen")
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
                Text("Monitore (Klick = Main)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if let count = viewModel.topology?.displays.count {
                    Text("\(count) aktiv")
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
                    Text("ASCII-Auflösung")
                        .font(.caption)
                    Spacer()
                    Text("\(Int(viewModel.targetCols.rounded())) Spalten")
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
                    Text("Outline-Stärke")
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
                    Text("Ambient-Intensität")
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

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Darstellung (Light / Dark)")
                        .font(.caption)
                    Spacer()
                    if viewModel.renderTheme == .auto {
                        Text("Aktiv: \(viewModel.resolvedThemeLabel)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Picker("Darstellung", selection: $viewModel.renderTheme) {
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
                    Text("Ambient-Modus")
                        .font(.caption)
                    Spacer()
                    if viewModel.ambientMode == .auto {
                        Text("Aktiv: \(viewModel.resolvedAmbientModeLabel)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Picker("Ambient-Modus", selection: $viewModel.ambientMode) {
                    Text("Auto").tag(AmbientMode.auto)
                    Text("Nebel").tag(AmbientMode.nebula)
                    Text("Mirror-Warp").tag(AmbientMode.mirrorWarp)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .onChange(of: viewModel.ambientMode) { _, newMode in
                    viewModel.onAmbientModeChanged?(newMode)
                }
            }

            Toggle("Weicher Loop-Übergang (Crossfade)", isOn: $viewModel.crossfadeEnabled)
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

    private var footerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle(
                    "Beim Anmelden starten",
                    isOn: Binding(
                        get: { viewModel.launchAtLogin },
                        set: { viewModel.setLaunchAtLogin($0) }
                    )
                )
                .toggleStyle(.checkbox)
                .font(.caption)

                Spacer()

                Button("Beenden") {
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
                Text("Keine Monitore erkannt")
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
