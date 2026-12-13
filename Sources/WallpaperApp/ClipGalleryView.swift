import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ClipGalleryView: View {
    @ObservedObject var viewModel: WallpaperViewModel
    @ObservedObject var thumbnailCache: ClipThumbnailCache

    private let columns = [
        GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 12)
    ]

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            contentArea
        }
        .frame(minWidth: 540, minHeight: 400)
        .onDrop(of: [.fileURL], isTargeted: $viewModel.isGalleryDropTargeted) { providers in
            WallpaperViewModel.handleDrop(providers: providers) { url in
                viewModel.handleDroppedFile(url)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color.accentColor, lineWidth: viewModel.isGalleryDropTargeted ? 2.5 : 0)
                .padding(4)
                .allowsHitTesting(false)
        )
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Clip-Galerie")
                    .font(.headline)
                HStack(spacing: 5) {
                    Image(systemName: viewModel.libraryFolderURL == nil ? "folder" : "folder.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(viewModel.libraryFolderURL?.lastPathComponent ?? "Kein Ordner gewählt")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer()

            Button("Ordner wählen…") {
                viewModel.openFolderPanel()
            }
            .controlSize(.small)

            Button("Clip hinzufügen…") {
                viewModel.openClipPanel()
            }
            .controlSize(.small)

            Button("Default-Motiv") {
                viewModel.clipError = nil
                viewModel.onSelectClip?(nil)
            }
            .controlSize(.small)
            .disabled(viewModel.clipURL == nil)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var contentArea: some View {
        let clips = viewModel.allLibraryClips
        if clips.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 32))
                    .foregroundStyle(.secondary)
                Text("Keine Clips in der Galerie")
                    .font(.subheadline.weight(.semibold))
                Text("Ordner wählen oder Videos/Bilder (.mp4, .mov, .png, .jpg) direkt hierher ziehen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
                Button("Ordner wählen…") {
                    viewModel.openFolderPanel()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
        } else {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(clips, id: \.self) { url in
                        galleryCard(for: url)
                    }
                }
                .padding(14)
            }
        }
    }

    private func galleryCard(for url: URL) -> some View {
        let isActive = url.standardizedFileURL == viewModel.clipURL?.standardizedFileURL
        let thumb = thumbnailCache.thumbnail(for: url)

        return Button {
            viewModel.clipError = nil
            viewModel.onSelectClip?(url)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    Group {
                        if let thumb {
                            Image(nsImage: thumb)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                        } else {
                            ZStack {
                                Color.primary.opacity(0.08)
                                Image(systemName: WallpaperViewModel.isImageURL(url) ? "photo" : "film")
                                    .font(.title3)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(height: 92)
                    .frame(maxWidth: .infinity)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 6))

                    if isActive {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(.white, Color.accentColor)
                            .padding(5)
                    }
                }

                Text(url.deletingPathExtension().lastPathComponent)
                    .font(.caption.weight(isActive ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(isActive ? Color.accentColor : Color.primary)
            }
            .padding(6)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isActive ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(isActive ? Color.accentColor : Color.primary.opacity(0.10), lineWidth: isActive ? 2 : 1)
            )
        }
        .buttonStyle(.plain)
        .help(url.lastPathComponent)
    }
}

@MainActor
final class ClipGalleryWindowController {
    private let panel: NSPanel

    init(viewModel: WallpaperViewModel, thumbnailCache: ClipThumbnailCache) {
        let hosting = NSHostingController(
            rootView: ClipGalleryView(viewModel: viewModel, thumbnailCache: thumbnailCache)
        )
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 420),
            styleMask: [.titled, .closable, .resizable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = "Clip-Galerie"
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.contentViewController = hosting
        panel.setContentSize(NSSize(width: 560, height: 420))
        panel.minSize = NSSize(width: 480, height: 340)
        self.panel = panel
    }

    func show() {
        if !panel.isVisible {
            panel.center()
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        panel.orderOut(nil)
    }
}
