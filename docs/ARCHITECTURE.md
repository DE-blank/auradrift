# Architektur & Modulstruktur

## 1. Zielbild & Design-Prinzipien

Native macOS-Menüleisten-App (**Swift 6 + AppKit + Metal**, Apple Silicon optimiert), die ein beliebiges Anime-Motiv (Bild oder kurzer Loop) live in scharfe ASCII-Kunst umwandelt und sich vollautomatisch an wechselnde 1–3-Monitor-Setups (MacBook, 16:9, 9:16, Ultrawide) anpasst.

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
│   ├── ASCIICore/               # Glyph-Atlas, Luminanz- + Sobel-Kanten-Mapping (Anime-Outlines)
│   ├── SceneSynthesis/          # Focal-Framing + richtungsabhängiges Image Quilting / Patch-Synthese
│   ├── MetalRenderer/           # Gemeinsames MTLDevice, CAMetalLayer-Desktop-Windows, Shaders.metal
│   ├── PowerGuard/              # Occlusion-Check pro Monitor, Akku/AC-FPS-Regelung, Sleep/Lock-Observer
│   ├── WallpaperPreviewCLI/     # Headless CLI zum Ausgeben beliebiger Test-Setups als PNG
│   └── WallpaperApp/            # Schlanke macOS Menu-Bar-App (LSUIElement, Drag & Drop, Settings)
└── Tests/
    ├── DisplayTopologyTests/    # Virtuelle 1–3-Monitor-Layouts, 4 Formate, Hotplug-Debouncing
    ├── ASCIICoreTests/          # Kontur-Erkennung, Zeichensatz-Dichte, Farbtreue
    ├── SceneSynthesisTests/     # Naht-Kontinuität, Richtungs-Plausibilität, Synthese-Laufzeit (<150 ms)
    └── PowerGuardTests/         # Deterministische FPS-State-Machine für Akku/Vollbild/Sleep
```

---

## 3. Datenfluss & System-Pipeline

```mermaid
flowchart LR
    subgraph Trigger["1. Nur bei Änderung (Hotplug / Motivwechsel)"]
        S["NSScreen.screens\n(1–3 Displays)"] --> DT["DisplayTopology\nMain-Erkennung & globales Grid"]
        IMG["Anime-Motiv\n(PNG / JPG / Loop)"] --> AC["ASCIICore\nSobel-Outlines + Luminanz"]
        DT --> CACHE{"Topology+Motiv\nim Cache?"}
        AC --> CACHE
        CACHE -- "Nein (~50–150 ms)" --> SYN["SceneSynthesis\nDirectional Image Quilting"]
        SYN --> BUF["Gecachter Cell-Buffer\n(pro Display als MTLTexture)"]
        CACHE -- "Ja (~0 ms)" --> BUF
    end

    subgraph Runtime["2. Laufender Betrieb (GPU, 0–20 FPS adaptiv)"]
        PG["PowerGuard\nAkku / Vollbild / Sleep"] --> SCHED[" Zentraler Frame-Scheduler"]
        BUF --> SHADER["Metal Fragment-Shader\nGlyph-Atlas + Regen/Partikel"]
        SCHED --> SHADER
        SHADER --> W1["Desktop-Window Screen 1"]
        SHADER --> W2["Desktop-Window Screen 2..3"]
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

### 4.2 `ASCIICore` – Anime-optimiertes ASCII-Mapping
Reine Helligkeits-Umwandlung lässt Anime-Artworks oft matschig wirken. Deshalb kombiniert `ASCIICore` zwei Kanäle:
* **Struktur-Kanal (Sobel-Gradient):** Erkennt starke Linien/Konturen und wählt richtungstreue Zeichen (`/`, `\`, `|`, `_`, `-`), wodurch Anime-Silhouetten, Architektur und Augen/Haare klar erkennbar bleiben.
* **Flächen-Kanal (Luminanz + Chrominanz):** Mappt weiche Farbverläufe und Schatten auf abgestufte Dichte-Zeichen (` `, `.`, `:`, `+`, `*`, `#`, `@`) unter Beibehaltung der leicht entsättigten/harmonisierten Originalfarbe.

### 4.3 `SceneSynthesis` – Format-Anpassung & Richtungs-Erweiterung
Statt das Motiv auf Ultrawide/9:16 hart abzuschneiden oder auf Nebenmonitoren zu duplizieren:
1. **Main-Monitor Framing:** Das Hauptmotiv wird seitenverhältnistreu um seinen Focal-Point auf dem Main-Monitor platziert. Bleiben am Main-Monitor Ränder frei (links/rechts bei Ultrawide, oben/unten bei 9:16), gehören diese bereits zur Erweiterungszone.
2. **Directional Image Quilting (Efros-Freeman auf dem ASCII-Grid):**
   * Arbeitet direkt auf kleinen ASCII-Patches (z. B. `6×6` Zellen) statt auf Millionen Rohpixeln – dadurch extrem schnell und ohne WFC-Widersprüche.
   * **Richtungstreue:** Für Zellen *oberhalb* des Motivs (oder auf einem oberen Monitor) werden ausschließlich Quell-Patches aus dem oberen Randstreifen des Motivs (z. B. Himmel/Wolken/Sterne) herangezogen; für Zellen *unterhalb* nur aus dem unteren Randstreifen (z. B. Wasser/Asphalt/Schatten/Stadtlichter); analog links und rechts.
   * Nähte zwischen Patches werden über den Pfad minimaler Farb-/Dichte-Differenz verschnitten und auf Nebenmonitoren leicht abgedunkelt (~75–85 % Helligkeit), damit Fenster und Code optimal lesbar bleiben.
3. **Layout-Cache:** Das fertige Grid wird unter `(MotivHash + TopologyFingerprint)` im Speicher/Disk-Cache abgelegt. Steckst du an ein bekanntes Setup um, steht das 3-Monitor-Bild ohne Neuberechnung sofort bereit.

### 4.4 `MetalRenderer` & `PowerGuard` – Effizienz auf Apple Silicon
* **Ein `MTLDevice`, ein Glyph-Atlas:** Alle Monitore teilen sich dieselbe Pipeline und Texturen. Pro Bildschirm existiert lediglich ein leichtgewichtiges, rahmenloses `NSWindow` auf `CGWindowLevelForKey(.desktopWindow)` mit `ignoresMouseEvents = true` und `CAMetalLayer`.
* **GPU-only Live-Atmosphäre:** Subtile Bewegungen (leichter ASCII-Regen, schwebende Partikel/Kirschblüten in offenen Himmelsbereichen, sanftes Zeichen-Schimmern) laufen rein mathematisch im Fragment-Shader anhand einer Effekt-Maske – **0 % CPU-Last pro Frame**.
* **Adaptive FPS-Stufen (`PowerGuard`):**
  * Netzteil (AC), Monitor sichtbar: **20 FPS**
  * Akkubetrieb, Monitor sichtbar: **12 FPS**
  * macOS-Stromsparmodus (*Low Power Mode*): **0 FPS** (einmaliges Rendern als statisches ASCII-Wallpaper)
  * Monitor zu ≥ 95 % durch Fenster/Vollbild-App verdeckt: **0 FPS nur auf diesem Monitor**
  * Display-Sleep / Lockscreen: **Kompletter Timer-Stopp (0 Wakeups/s)**
