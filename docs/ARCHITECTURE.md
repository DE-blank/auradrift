# Architektur & Modulstruktur

## 1. Zielbild & Design-Prinzipien

Schlanke native macOS-Menüleisten-App (**Swift + AppKit + Metal + AVFoundation**, Apple Silicon optimiert), die kurze **Anime-Video-Loops (H.264/HEVC `.mp4`/`.mov`)** sowie Standbilder live in gestochen scharfe ASCII-Kunst umwandelt und sich automatisch an wechselnde 1–3-Monitor-Setups (MacBook, 16:9, 9:16, Ultrawide) anpasst.

### Die vier Kernprinzipien
1. **GPU-first (Zero-Copy Video → Metal ASCII):**
   Kein CPU-seitiges Text-Grid im Renderpfad. `AVFoundation` (`AVPlayerItemVideoOutput` + `CVMetalTextureCache`) liefert das aktuelle Video-Frame direkt über den Apple-Silicon-Hardware-Decoder als Metal-Textur. Der Fragment-Shader berechnet Sobel-Outlines, Luminanz und Glyph-Lookup in Echtzeit – dadurch funktioniert der **Live-Auflösungs-Slider** („Symbole pro Bildschirm“) sofort und verlustfrei.
2. **Kein Transcoding in der App (klare Input-Formate):**
   Die App bleibt frei von `ffmpeg`-Abhängigkeiten und Lizenzfragen. Sie akzeptiert nativ macOS-Hardware-Formate (**`.mp4`/`.mov` mit H.264 oder HEVC** sowie **`.png`/`.jpg`**). Empfohlenes Format für minimalen Akkuverbrauch: `640×360` bis `1280×720`, `15–20 FPS`, nahtloser Loop (~2–10 MB Dateigröße). Konvertierung von z. B. 4K-`.webm` liegt bewusst beim Nutzer.
3. **Generische, lebendige Nebenmonitore (ohne KI, ohne Hardcoding):**
   Beim Laden eines Clips extrahiert ein leichtgewichtiger `ClipAnalyzer` einmalig ein kompaktes **`AmbientProfile`** (Hintergrundfarbe, dominante Glow-Akzentfarben, 4-Kanten-Profil, Bewegungsrichtung & Partikel-/Nebel-Charakteristik). Ein einziger GPU-Ambient-Shader erzeugt daraus auf Nebenmonitoren und Format-Rändern ruhige, nie statische Bewegung.
4. **Zero-Waste Power Management (`PowerGuard`):**
   Rendering läuft über `NSScreen.displayLink` (macOS 14+) mit adaptiver Ziel-Framerate (AC: 20 FPS, Akku: 12 FPS, Low Power Mode: 0 FPS Standbild). Verdeckte Bildschirme und Lockscreen/Sleep pausieren automatisch.

---

## 2. Geplante Repository- & SwiftPM-Struktur

Entkoppelte Module (Start im pragmatischen Swift-5-Language-Mode für reibungslose AppKit/Metal/AVFoundation-Integration, reine Logik-Module sauber `Sendable` und headless testbar):

```text
auradrift/
├── Package.swift
├── docs/
│   ├── ARCHITECTURE.md          # Systemdesign & Datenfluss (diese Datei)
│   ├── ROADMAP.md               # Vertical-Slice-Meilensteine (M1–M3) & Arbeitspakete
│   └── TESTING.md               # Test-, Simulations- & Akku-Benchmark-Strategie
├── Sources/
│   ├── DisplayTopology/         # Monitor-Erkennung, Main-Heuristik, globales Koordinatensystem
│   ├── ClipAnalysis/            # Generischer ClipAnalyzer -> AmbientProfile (Farben, Flow, Kanten)
│   ├── MetalRenderer/           # AVFoundation Zero-Copy-Player, Glyph-Atlas, Offscreen-Snapshots, Shaders.metal
│   ├── PowerGuard/              # Occlusion-Observer, Akku/AC-FPS-Regelung, LockScreenPowerPolicy
│   ├── LockScreenSupport/       # Shared IPC-Store (/Users/Shared/Auradrift/lockscreen/), Clip-/Snapshot-Staging
│   ├── AuradriftSaver/          # Natives ScreenSaverView-Bundle (MH_BUNDLE) für Live/Static Lock Screen
│   └── WallpaperApp/            # Schlanke macOS Menu-Bar-App (LSUIElement, Popover, Lock-Screen-Sync & Installer)
└── Tests/
    ├── DisplayTopologyTests/    # Virtuelle 1–3-Monitor-Layouts, 4 Formate, Hotplug-Debouncing
    ├── ClipAnalysisTests/       # AmbientProfile-Extraktion (Farben, Flow-Richtung, Kantenprofile)
    ├── PowerGuardTests/         # Deterministische FPS-State-Machine & LockScreenPowerPolicy
    ├── MetalRendererTests/      # Shader-Alignment, Framing, ColorAdjustment & Offscreen-PNG-Snapshots
    └── LockScreenSupportTests/  # LockScreenState JSON-Roundtrip, Clip-Staging & Snapshot-Pruning
```

---

## 3. Datenfluss & System-Pipeline

```mermaid
flowchart LR
    subgraph Input["1. Einmalig beim Laden eines Clips"]
        SRC["Nativer Clip\n(.mp4/.mov H.264/HEVC\noder .png/.jpg)"] --> ANA["ClipAnalysis\nFarben, 4 Kanten, Flow & Partikel"]
        ANA --> PROF["AmbientProfile\n(~1 KB, gecacht pro Clip)"]
    end

    subgraph Runtime["2. Laufender Betrieb (GPU-only, 0–20 FPS via DisplayLink)"]
        SRC --> AV["AVPlayer + CVMetalTextureCache\n(Apple Silicon HW-Decoder, Zero-Copy)"]
        S["NSScreen.screens\n(1–3 Displays)"] --> DT["DisplayTopology\nMain + Nachbar-Richtungen"]
        PG["PowerGuard\nOcclusion / Akku / Sleep"] --> DL["NSScreen.displayLink\n(adaptive FPS)"]
        AV --> SHADER["Metal Fragment-Shader\nLive-ASCII (Dichte-Slider) + Sobel-Outlines\n+ Ambient Flow-Field & Drift-Partikel"]
        PROF --> SHADER
        DT --> SHADER
        DL --> SHADER
        SHADER --> W1["Main-Monitor\n(Motiv + weicher Rand-Übergang)"]
        SHADER --> W2["Nebenmonitore\n(ruhiges Ambient-ASCII)"]
    end
```

---

## 4. Detailkonzepte der Kernmodule

### 4.1 `MetalRenderer` – Live-ASCII, Sobel-Outlines & variable Auflösung
* **Ein `MTLDevice`, ein CoreText-Glyph-Atlas:** Alle 1–3 Monitore teilen sich denselben Monospace-Texturatlas und dieselbe Metal-Pipeline. Pro Monitor existiert ein rahmenloses `NSWindow` auf `CGWindowLevelForKey(.desktopWindow)` mit `ignoresMouseEvents = true` und `CAMetalLayer`.
* **Anime-Kontur-Mapping im Fragment-Shader:**
  * **Struktur-Kanal (Sobel-Gradient):** Erkennt feine Linien (Wimpern, Haare, Schwert, Aura) direkt auf der Video-Textur und wählt richtungstreue Kontur-Glyphen (`/`, `\`, `|`, `_`).
  * **Flächen-Kanal (Luminanz + Originalfarbe):** Mappt Flächen und Glow auf abgestufte Dichte-Zeichen (` `, `.`, `:`, `+`, `*`, `#`, `@`).
* **Variable ASCII-Auflösung (Live-Slider):** Die gewünschte Symbol-Dichte (`cellSizePt` bzw. Spalten pro Bildschirm) wird als Uniform an den Shader übergeben – Änderungen wirken in Echtzeit auf allen Monitoren.
* **Prozedurales Default-Motiv:** Ohne geladenen Clip rendert der Shader eine eigene, rein prozedurale ASCII-Szene (ruhiger Sternen-/Regen-Flow) – keine fremden Video-Assets im App-Bundle.

### 4.2 `DisplayTopology` – Wechselnde Setups (~10 Monitore) & 4 Formate
* **Display-Fingerprint:** Identifiziert Monitore über `CGDirectDisplayID` + EDID-Merkmale (Vendor/Model/Auflösung), sodass wiederkehrende Setups stabil erkannt werden.
* **Main-Monitor-Bestimmung:**
  1. Optionaler Nutzer-Override für genau diese Monitor-Kombination (Switch-Option in der Menüleiste).
  2. Standard: **macOS-Primärbildschirm** (`NSScreen.screens.first`, Ursprung `(0,0)` mit aktiver Menüleiste).
* **4 Zielformate & relative Nachbarschaft:** Klassifiziert MacBook (16:10), 16:9, 9:16 (Hochkant) und Ultrawide (21:9/32:9) und berechnet die exakte relative Lage jedes Nebenmonitors (links, rechts, oben, unten) in einem gemeinsamen Top-Down-Koordinatensystem. Hotplug-Events werden über ~250 ms entprellt.

### 4.3 `ClipAnalysis` & lebendiger Ambient-Shader (Nebenmonitore & Ränder)
* **Automatische Analyse beim Laden (einmalig, ohne KI):**
  * **Farb- & Glow-Extraktion (HSV):** Trennt Grundton (z. B. Tiefschwarz) von 1–2 dominanten leuchtenden Akzentfarben.
  * **Bewegungs- & Element-Analyse (Frame-Differenz / Block-Flow):** Erkennt dominante Strömungsrichtung (aufsteigend, fallend, seitlich) und Gewichtung zwischen Nebel/Aura vs. kleinen Funken/Partikeln.
  * **4-Kanten-Profil:** Misst Farbe & Helligkeit entlang oberer, unterer, linker und rechter Kante.
* **GPU-Ambient-Shader (ruhig, aber nie statisch):**
  * **Main-Monitor-Ränder (Ultrawide / 9:16):** Seitenverhältnistreues Hauptmotiv mit weichem Alpha-Übergang in das Ambient-Feld.
  * **Nebenmonitore:** Erben das passende Kantenprofil und kombinieren ein langsam fließendes **ASCII-Curl-Noise-/Nebel-Feld** (`.`, `:`, `·`, `~`) mit dezenten **Drift-Partikeln** (`*`, `+`, `°`, `.`) in der extrahierten Akzentfarbe. *(Optional später erweiterbar um gedämpftes Mirror-Warp für Clips mit farbigem Hintergrund wie Himmel/Wasser.)*

### 4.4 `PowerGuard` – Adaptiver Energie-Schutz
* **Per-Monitor Occlusion:** Primär event-getrieben über `NSWindow.didChangeOcclusionStateNotification` (0 Polling). Falls Desktop-Level-Fenster unter macOS Sonderfälle zeigen, dient ein rein event-basierter `CGWindowListCopyWindowInfo`-Check bei App-/Space-Wechsel als Fallback.
* **Adaptive FPS-Stufen:**
  * Netzteil (AC), Monitor sichtbar: **20 FPS**
  * Akkubetrieb, Monitor sichtbar: **12 FPS**
  * macOS-Stromsparmodus (*Low Power Mode*): **0 FPS** (statisches Frame)
  * Monitor verdeckt / Vollbild-App: **0 FPS** (nur auf diesem Monitor)
  * Display-Sleep / Lockscreen: **DisplayLink gestoppt (0 Wakeups/s)**

### 4.5 Hybrid Lock Screen (`LockScreenSupport` & `AuradriftSaver`)
* **Eingebettetes `.saver`-Bundle + 1-Klick-Installer:** `scripts/build-app.sh` kompiliert `AuradriftSaver` zusätzlich als `Mach-O 64-bit bundle` (`Auradrift.saver`) und bettet es in `Auradrift.app/Contents/Resources/` ein. `ScreenSaverInstaller` installiert/aktualisiert es per Knopfdruck nach `~/Library/Screen Savers/Auradrift.saver`.
* **Sandbox-sicherer Shared IPC Store (`/Users/Shared/Auradrift/lockscreen/`):** Da macOS' `legacyScreenSaver.appex` unter einer restriktiven Sandbox läuft, spiegelt `LockScreenSharedStore` die aktuelle `state.json`, den aktiven Clip (bevorzugt via Hardlink ohne doppelten Speicherverbrauch) und vorgerenderte Display-Snapshots (`OffscreenSnapshotRenderer`) außerhalb geschützter Benutzerordner.
* **Kombination aus Option 1 (Statischer Fallback) & Option 2 (Live-Saver):**
  * **Statischer Wallpaper-Sync (`LockScreenWallpaperSync`):** Sichert beim Aktivieren die bisherigen macOS-Wallpaper (und stellt sie bei `Off` wieder her), rendert pro Display hochauflösende ASCII-/Ambient-PNGs und setzt sie via `NSWorkspace.setDesktopImageURL` (Ambient zuerst, Main zuletzt, damit macOS' globaler Lock-Screen-Fallback das Main-Motiv zeigt).
  * **Live-Bildschirmschoner (`AuradriftScreenSaverView`):** Nutzt denselben `ASCIIFrameEncoder` und `SaverVideoFeedRegistry`, ordnet Displays unter ViewBridge zuverlässig über die View-Größe (`pointWidth`/`pointHeight`) zu, treibt Live-Frames über einen expliziten `RunLoop.main`-`Timer` und schaltet über `LockScreenPowerPolicy` je nach Modus (**Off**, **Static**, **AC Live**, **Live**) zwischen Live-Animation (AC 20 fps / Akku 12 fps) und statischem PNG-Fallback (Akku bei *AC Live* bzw. Low Power Mode) um.
* **Instant Live Lock:** Der Button **Lock Live** im Popover (bzw. eine macOS *Aktive Ecke → Bildschirmschoner starten* zusammen mit *Passwort erforderlich: Sofort*) startet `ScreenSaverEngine.app` direkt in `0 s` animiert, während `Cmd+Ctrl+Q` und die Touch-ID-Sperrtaste systembedingt zunächst den statischen Lock-Screen-Snapshot anzeigen.

---

## 5. Hinweis zur Clip-Vorbereitung (außerhalb der App)

Falls Quellvideos als 4K-`.webm` (AV1/VP9) vorliegen, lassen sie sich vorab einmalig mit `ffmpeg` in ein akkuschonendes, macOS-natives Loop-`.mp4` umwandeln:

```bash
ffmpeg -i input.webm -vf "scale=640:-2,fps=20" -c:v libx264 -pix_fmt yuv420p -crf 22 -an output_loop.mp4
```
