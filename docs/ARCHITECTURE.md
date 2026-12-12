# Architektur & Modulstruktur

## 1. Zielbild & Design-Prinzipien

Native macOS-Menüleisten-App (**Swift 6 + AppKit + Metal**, Apple Silicon optimiert), die beliebige **kurze Anime-Video-Loops (typisch 2–10 s mit subtiler Bewegung wie Blinzeln, Haaren oder Lichtern)** – sowie Standbilder – generisch (Plug & Play, ohne Hardcoding) live in scharfe ASCII-Kunst umwandelt und sich vollautomatisch an wechselnde 1–3-Monitor-Setups (MacBook, 16:9, 9:16, Ultrawide) anpasst.

### Die drei Kernprinzipien
1. **Strikte Trennung von Layout-Synthese und Live-Rendering:**
   Teure Berechnungen (Monitor-Geometrie, Bild-zu-ASCII-Analyse, richtungsabhängige Erweiterung auf Nachbar-Monitore) laufen **nur einmalig** bei einem Monitor- oder Motiv-Wechsel (~50–150 ms) und werden gecacht. Im laufenden Betrieb zeichnet Metal lediglich ein fertiges ASCII-Zellgitter plus leichte prozedurale Shader-Effekte.
2. **Ein globales virtuelles ASCII-Canvas:**
   Alle angeschlossenen Bildschirme werden anhand ihrer echten räumlichen Anordnung (`NSScreen.frame`) in ein gemeinsames, DPI-normiertes ASCII-Zellgitter projiziert. Dadurch laufen Erweiterungen über Monitor-Ränder hinweg (links, rechts, oben, unten) mathematisch nahtlos weiter.
3. **Zero-Waste Power Management (`PowerGuard`):**
   Jeder Monitor wird einzeln auf Verdeckung (Vollbild/maximierte Fenster) geprüft. Verdeckte Monitore kosten 0 GPU-Frames; gesperrter Bildschirm oder macOS-Stromsparmodus stoppen den Render-Loop komplett.

---

## 2. Geplante Repository- & SwiftPM-Struktur

Die Logik wird in entkoppelte Swift-Package-Module aufgeteilt, damit Geometrie, Bildsynthese und Stromspar-Logik **komplett headless** (ohne echte angeschlossene Monitore) automatisiert getestet werden können:

```text
brunoswallpaper/
├── Package.swift
├── docs/
│   ├── ARCHITECTURE.md          # Systemdesign & Datenfluss (diese Datei)
│   ├── ROADMAP.md               # Meilensteine & Arbeitspakete
│   └── TESTING.md               # Test-, Simulations- & Akku-Benchmark-Strategie
├── Sources/
│   ├── DisplayTopology/         # Monitor-Erkennung, Main-Heuristik, globales Koordinatensystem
│   ├── ClipImport/              # ffmpeg-Import (.webm/AV1/VP9/MP4/MOV), persistenter Clip-Cache & ClipAnalyzer
│   ├── ASCIICore/               # Glyph-Atlas, Luminanz- + Sobel-Kanten-Mapping, variable ASCII-Dichte
│   ├── SceneSynthesis/          # Focal-Framing, AmbientProfile-Generierung & Erweiterungs-Strategien
│   ├── MetalRenderer/           # Gemeinsames MTLDevice, CAMetalLayer-Desktop-Windows, Live-ASCII- & Ambient-Shader
│   ├── PowerGuard/              # Occlusion-Check pro Monitor, Akku/AC-FPS-Regelung, Sleep/Lock-Observer
│   ├── WallpaperPreviewCLI/     # Headless CLI zum Ausgeben beliebiger Test-Setups als PNG
│   └── WallpaperApp/            # Schlanke macOS Menu-Bar-App (LSUIElement, Drag & Drop, Dichte-Slider)
└── Tests/
    ├── DisplayTopologyTests/    # Virtuelle 1–3-Monitor-Layouts, 4 Formate, Hotplug-Debouncing
    ├── ClipImportTests/         # AmbientProfile-Extraktion (Farben, Flow-Richtung, Partikel-Erkennung)
    ├── ASCIICoreTests/          # Kontur-Erkennung, Zeichensatz-Dichte, Farbtreue
    ├── SceneSynthesisTests/     # Naht-Kontinuität, Richtungs-Plausibilität, Algorithmen-Vergleich
    └── PowerGuardTests/         # Deterministische FPS-State-Machine für Akku/Vollbild/Sleep
```

---

## 3. Datenfluss & System-Pipeline

```mermaid
flowchart LR
    subgraph Import["1. Einmaliger Import (ffmpeg + Analyse, persistent gecacht)"]
        SRC["4K Video / Bild\n(.webm AV1/VP9, .mp4, .png)"] --> FF["ClipImport (ffmpeg)\nDownscale ~640x360 @ 15-20 FPS"]
        FF --> CACHE["Persistenter Clip-Cache\n(kompakte Frames + AmbientProfile.json)"]
        FF --> ANA["ClipAnalyzer (ohne KI)\nFarben, Flow-Richtung, Partikel, Kanten"]
        ANA --> CACHE
    end

    subgraph Runtime["2. Laufender Betrieb (GPU, 0–20 FPS adaptiv, variable ASCII-Dichte)"]
        S["NSScreen.screens\n(1–3 Displays)"] --> DT["DisplayTopology\nMain + Nachbar-Richtungen"]
        PG["PowerGuard\nAkku / Vollbild / Sleep"] --> SCHED["Zentraler Frame-Scheduler"]
        CACHE --> SHADER["Metal Live-Shader\nASCII-Raster (Slider) + Sobel-Outlines\n+ Ambient Flow-Field & Drift-Partikel"]
        DT --> SHADER
        SCHED --> SHADER
        SHADER --> W1["Main-Monitor (Motiv + Rand-Übergang)"]
        SHADER --> W2["Nebenmonitore (ruhiges Ambient-ASCII)"]
    end
```

---

## 4. Detailkonzepte der Kernmodule

### 4.1 `DisplayTopology` – Wechselnde Setups (~10 Monitore) & 4 Formate
* **Display-Fingerprint:** Identifiziert Monitore stabil über `CGDirectDisplayID` + EDID-Merkmale (Vendor/Model/Auflösung), sodass wiederkehrende Setups (z. B. Büro-Dock vs. Home-Office vs. MacBook unterwegs) sofort wiedererkannt werden.
* **Main-Monitor-Bestimmung (Prioritätskette):**
  1. Optional vom Nutzer gesetzter Override für genau diese Monitor-Kombination (Switch-Option in der Menüleiste).
  2. Standard: **macOS-Primärbildschirm** (`NSScreen.screens.first`, Ursprung `(0,0)` mit aktiver Menüleiste).
* **Format-Klassifikation & logisches Zellgitter:**
  * Berechnet die ASCII-Zellgröße in **logischen Punkten** (z. B. `8×16 pt`, Retina-skaliert über `backingScaleFactor`), damit Zeichen auf einem MacBook-Display, einem 4K-16:9, einem 9:16-Portrait-Monitor und einem Ultrawide physisch gleich groß und gestochen scharf erscheinen.
  * Übersetzt jedes Display-Rechteck in ganzzahlige Zell-Koordinaten `(gridX, gridY, cols, rows)` relativ zum Main-Monitor.

### 4.2 `ClipImport` & `ClipAnalyzer` – Persistenter Cache & generische Atmosphären-Analyse (ohne KI)
Um beliebige Formate (inkl. 4K `.webm` mit AV1/VP9, die macOS `AVFoundation` nicht nativ decodiert) akkuschonend und **ohne Hardcoding** zu verarbeiten, läuft beim einmaligen Import eines Clips folgende Pipeline:
1. **Kompakter Persistenz-Cache (`ffmpeg`):** Das Quellvideo wird einmalig auf eine kompakte Arbeitsauflösung (z. B. `640×360` bei `15–20 FPS`) konvertiert und persistent unter `Application Support` abgelegt (~2–15 MB pro Clip). Dadurch läuft im Alltag kein 4K-AV1-Decoder mehr **und** die ASCII-Auflösung (Symbole pro Bildschirm) bleibt jederzeit live änderbar, ohne neu zu importieren.
2. **Automatischer `ClipAnalyzer` → `AmbientProfile.json` (~1 KB):**
   * **Farb- & Glow-Extraktion (HSV-Clustering):** Trennt automatisch Hintergrund-Grundfarbe von dominanten leuchtenden Akzentfarben (z. B. Rot, Gold, Eisblau, Smaragdgrün).
   * **Bewegungs- & Element-Analyse (Frame-Differenz + Block-Optical-Flow):** Erkennt automatisch die vorherrschende Bewegungsrichtung (aufsteigend, fallend, seitlich) und unterscheidet zwischen **kleinen isolierten Funken/Partikeln** (hoher Kontrast, kleine Fläche → Partikeldichte & -größe) und **großflächigen Nebel-/Aura-Strömungen** (Flow-Turbulenz).
   * **4-Kanten-Profil:** Misst Farb-, Helligkeits- und Energieverteilung an oberer, unterer, linker und rechter Kante, damit Nachbar-Monitore nahtlos in der jeweiligen Richtung anschließen.

### 4.3 `ASCIICore` & `SceneSynthesis` – Anime-Outlines, variable Auflösung & lebendige Nebenmonitore
* **Variable ASCII-Auflösung in Echtzeit:** Die Zellgröße (`cellSizePt`, z. B. von fein `5×10 pt` bis retro-grob `16×32 pt`, oder direkt als „Spalten pro Bildschirm“) wird als Uniform an den Metal-Shader übergeben. Ein einziger Slider ändert die Symbol-Dichte sofort und verlustfrei für alle Monitore.
* **Anime-Kontur-Mapping:** Kombiniert im Shader einen **Sobel-Gradienten** (scharfe Linien wie Wimpern, Haare, Schwert → `/`, `\`, `|`, `_`) mit dem **Flächen-/Luminanz-Kanal** (` `, `.`, `:`, `+`, `*`, `#`, `@`) in den Originalfarben.
* **Ruhige, aber nie statische Nebenmonitore (100 % GPU):**
  * **Basis:** Nahtlose Übernahme des jeweiligen 4-Kanten-Profils (optional kombiniert mit dem Gewinner aus dem Algorithmen-Vergleich `WP-2.6`, z. B. gedämpfte Rand-Erweiterung/Quilting bei farbigen Hintergründen).
  * **Schicht A (ASCII-Flow-Field):** Langsam treibendes Curl-Noise-/Nebel-Feld in Grund- und Akzentfarbe, gesteuert durch den automatisch erkannten Richtungsvektor aus `AmbientProfile`.
  * **Schicht B (Ruhige Drift-Partikel):** Dezente schwebende ASCII-Funken (`*`, `+`, `°`, `.`) in der automatisch extrahierten Akzentfarbe, deren Dichte und Geschwindigkeit sich direkt aus der Clip-Analyse ergeben.

### 4.4 `MetalRenderer` & `PowerGuard` – Effizienz auf Apple Silicon
* **Ein `MTLDevice`, ein Glyph-Atlas:** Alle Monitore teilen sich dieselbe Pipeline und Texturen. Pro Bildschirm existiert lediglich ein leichtgewichtiges, rahmenloses `NSWindow` auf `CGWindowLevelForKey(.desktopWindow)` mit `ignoresMouseEvents = true` und `CAMetalLayer`.
* **GPU-only Live-Atmosphäre:** Subtile Bewegungen (leichter ASCII-Regen, schwebende Partikel/Kirschblüten in offenen Himmelsbereichen, sanftes Zeichen-Schimmern) laufen rein mathematisch im Fragment-Shader anhand einer Effekt-Maske – **0 % CPU-Last pro Frame**.
* **Adaptive FPS-Stufen (`PowerGuard`):**
  * Netzteil (AC), Monitor sichtbar: **20 FPS**
  * Akkubetrieb, Monitor sichtbar: **12 FPS**
  * macOS-Stromsparmodus (*Low Power Mode*): **0 FPS** (einmaliges Rendern als statisches ASCII-Wallpaper)
  * Monitor zu ≥ 95 % durch Fenster/Vollbild-App verdeckt: **0 FPS nur auf diesem Monitor**
  * Display-Sleep / Lockscreen: **Kompletter Timer-Stopp (0 Wakeups/s)**
