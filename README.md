# Auradrift

A native macOS live wallpaper engine built with Metal and SwiftUI. It renders looping video or still images as real-time ASCII art on your main display and seamlessly extends the scene onto secondary displays with procedural ambient shaders.

## Features

- **Real-Time Metal ASCII Rendering:** Converts video frames (`AVFoundation` + `CVMetalTextureCache`) and still images (`mp4`, `mov`, `png`, `jpg`, `jpeg`, `webp`, `tiff`, `heic`) into glyph matrices on the GPU with Sobel edge outlines and adjustable density (`120`–`1600` columns).
- **Multi-Display Ambient Continuation:** Automatically detects your monitor layout (`DisplayTopology`), lets you pick the main ASCII display in the menu-bar popover, and drives secondary displays with matching procedural shaders.
- **Two Ambient Modes + Auto Detection:**
  - **Nebula:** Procedural mist tinted by colors and motion extracted from the active clip (`ClipAnalysis`).
  - **Mirror-Warp:** Stretches and softly blurs the video edges onto adjacent displays for an uninterrupted panoramic transition.
  - **Auto:** Chooses between Nebula and Mirror-Warp based on the clip's average luminance (with an active indicator in the menu bar).
- **Dark, Light, and Auto Themes:** Switch manually between Dark and Light (`Luminous Tinted-Cell`) rendering or use **Auto**, which adapts to the clip's brightness and displays the active choice.
- **Live Color Shift & Custom Palette:** Rotate hues across the entire ASCII video and secondary displays using a clip-anchored color-spectrum slider (with smart colorization for desaturated/monochrome clips), or override the **Base** and **Accent** palette colors directly.
- **Smooth Loop Crossfade:** Optionally blends the final frames of a clip into the opening frames to hide hard loop cuts.
- **Menu-Bar Library & Gallery:** Runs as a lightweight menu-bar agent (`LSUIElement`, no Dock icon) with live sliders, a 16:9 clip preview, a recent-clips list with thumbnails, a watched library folder with a visual gallery window, and **Launch at Login** support.
- **Adaptive Power Management (`PowerGuard`):** Targets 20 fps on AC power and 12 fps on battery, freezes on a static frame (`0 fps`) in Low Power Mode, and pauses rendering when a display is covered by fullscreen windows or the screen is locked.
- **Hybrid Lock Screen (Live `.saver` + Static Fallback):** Syncs a native macOS Screen Saver bundle (`Auradrift.saver`, embedded in `Auradrift.app` with 1-click installation) and static ASCII system wallpaper snapshots. Supports four modes: **Off**, **Static**, **AC Live** (live at 20 fps on AC, static fallback on battery/Low Power), and **Live** (live at 20 fps on AC and 12 fps on battery, static in Low Power).

## Requirements

- macOS 14.0 (Sonoma) or later
- Apple Silicon / Metal-compatible GPU
- Swift 6 toolchain (Xcode or Xcode Command Line Tools) to build from source

## Build & Install

Clone the repository and build a standalone `.app` bundle:

```zsh
git clone https://github.com/DE-blank/auradrift.git
cd auradrift
./scripts/build-app.sh
```

This creates an ad-hoc signed bundle at `dist/Auradrift.app`. You can open it directly, move it to `/Applications`, or build and install in one step:

```zsh
./scripts/build-app.sh --install
open /Applications/Auradrift.app
```

> **Note:** `scripts/build-app.sh` uses ad-hoc code signing (`codesign --sign -`). If you share the compiled `.app` with another Mac, Gatekeeper may warn on first launch unless it is signed with an Apple Developer ID or opened via **Right-Click -> Open**.

## Running from the CLI

You can also run the app directly through Swift Package Manager and override persisted settings with flags:

```zsh
swift run WallpaperApp --clip /path/to/video.mp4 --cols 640 --fps 20 --edge 0.18 --ambient 1.0
```

Available flags:

| Flag | Description | Default |
| --- | --- | --- |
| `--clip <path>` | Video or image file to load on launch | Last used clip |
| `--cols <int>` | ASCII grid columns on the main display (`>= 16`) | `560` |
| `--fps <int>` | Override target frame rate (`>= 1`) | Adaptive (`PowerGuard`) |
| `--edge <float>` | Sobel outline blend strength (`0.0`–`1.0`) | `0.18` |
| `--ambient <float>` | Secondary-display ambient intensity (`0.0`–`1.5`) | `1.0` |

## Usage

1. Launch **Auradrift** and click the menu-bar icon in the top-right status bar.
2. **Choose Media:** Open **Gallery…** to pick or drop individual clips, or set a watched folder via **Folder…** (or drag a file/folder directly onto the popover). Recently used clips appear as clickable rows with thumbnails.
3. **Select Main Display:** In the display map under **Displays (click to set main)**, click any connected monitor to make it the main ASCII display. Secondary monitors automatically show the ambient extension.
4. **Tune the Look:**
   - **ASCII Resolution** (`120`–`1600` cols): Controls glyph size and detail.
   - **Outline Strength** (`0 %`–`100 %`): Controls Sobel edge emphasis.
   - **Ambient Intensity** (`0 %`–`150 %`): Adjusts brightness on secondary displays.
   - **Color Shift & Base/Accent:** Click or drag along the clip-anchored spectrum bar to recolor video and ambient displays together, override **Base** / **Accent** colors, or click Reset (`↺`) to restore the original clip palette.
   - **Appearance (Light / Dark):** `Auto`, `Dark`, or `Light`.
   - **Ambient Mode:** `Auto`, `Nebula`, or `Mirror-Warp`.
   - **Smooth Loop Crossfade:** Blends clip loop boundaries.
   - **Lock Screen:** Choose between `Off`, `Static`, `AC Live`, or `Live`. For live modes, click **Install Screen Saver…** in the popover and select **Auradrift** once in *System Settings → Screen Saver*. Use **Lock Live** in the popover (or configure a macOS Hot Corner → *Start Screen Saver* alongside *System Settings → Lock Screen → Require password after screen saver begins: Immediately*) for instant `0 s` animated locking, since macOS's Touch ID lock button and `Cmd+Ctrl+Q` show the synced static wallpaper snapshot first.
5. Settings are saved automatically in `UserDefaults` (`auradrift.appSettings`) and restored on launch.

## Architecture & Tests

The codebase is split into modular Swift targets under `Sources/`:

- `DisplayTopology` — Monitor arrangement, aspect ratios, main-display persistence, and hotplug debouncing.
- `ClipAnalysis` — Frame luminance, accent palette, and optical-flow extraction for ambient matching.
- `PowerGuard` — Pure state machine mapping AC/battery/Low Power/occlusion/lock state (and Lock Screen AC/battery policy) to frame rates.
- `MetalRenderer` — `AVFoundation` texture pipeline, `ASCIIShader.metal`, `AmbientShader.metal`, offscreen PNG snapshot renderer, crossfade cache, and multi-display coordinator.
- `LockScreenSupport` — Shared state and sandbox-safe clip/snapshot staging store for the Lock Screen bundle.
- `AuradriftSaver` — Native `ScreenSaverView` bundle rendering live or static ASCII/Ambient frames behind the macOS Lock Screen.
- `WallpaperApp` — Menu-bar agent, SwiftUI popover, thumbnail cache, gallery window, system wallpaper sync, and CLI entry point.

Additional documentation lives in [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md), [`docs/ROADMAP.md`](docs/ROADMAP.md), and [`docs/TESTING.md`](docs/TESTING.md).

Run the test suite with:

```zsh
swift test
```

If you are using standalone Command Line Tools instead of full Xcode and Swift Testing macros fail to resolve, pass the testing plugin path explicitly:

```zsh
swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
```

## License

MIT License — see [LICENSE](LICENSE) for details.
