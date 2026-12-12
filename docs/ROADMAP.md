# Roadmap: Zwischenziele & Arbeitspakete

Jeder Meilenstein (M0–M5) liefert ein **eigenständig testbares Zwischenergebnis** mit klaren Abnahmekriterien (*Definition of Done*).

```mermaid
flowchart LR
    M0["M0: Fundament\n& Grid-Typen"] --> M1["M1: Multi-Monitor\nTopologie"]
    M0 --> M2["M2: Anime-ASCII &\nQuilting-Synthese"]
    M1 --> M2
    M2 --> M3["M3: Metal Desktop\nLive-Renderer"]
    M3 --> M4["M4: PowerGuard\n& Setup-Cache"]
    M4 --> M5["M5: Menu-Bar-App\n& Feinschliff"]
```

---

## M0 – Projekt-Fundament & Kern-Datenmodelle
**Zwischenziel:** Kompilierendes Swift-Package (Swift 6, macOS / Apple Silicon) mit Basis-Datenstrukturen für ASCII-Zellen, Farb-Grids und Monitor-Beschreibungen sowie lauffähiger `swift test`-Pipeline.

| ID | Arbeitspaket | Inhalt & Ergebnisse |
| :--- | :--- | :--- |
| **WP-0.1** | SwiftPM Setup | `Package.swift` mit strikter Modul-Trennung (`DisplayTopology`, `ClipImport`, `ASCIICore`, `SceneSynthesis`, `MetalRenderer`, `PowerGuard`, `WallpaperPreviewCLI`, `WallpaperApp`) + `.gitignore`. |
| **WP-0.2** | Core Grid-Typen | Kompakte, GPU-freundliche Structs: `ASCIICell` (Glyph-Index, Foreground/Background-RGB, Effekt-Gewicht), `ASCIIBuffer2D`, `AspectCategory` (`macBook`, `landscape16x9`, `portrait9x16`, `ultrawide`). |
| **WP-0.3** | Test-Fixtures | Synthetische Testbilder (Kontur-/Farbverlauf-Muster) und Mock-Display-Profile für Unit-Tests. |

* **Definition of Done (M0):** `swift build` und `swift test` laufen fehlerfrei und ohne Concurrency-Warnungen durch.

---

## M1 – Multi-Monitor-Topologie & Main-Monitor-Intelligenz (`DisplayTopology`)
**Zwischenziel:** Jede beliebige Kombination aus 1–3 Monitoren (aus 10+ wechselnden Geräten) wird stabil erkannt, der Main-Monitor bestimmt und alle Displays in ein gemeinsames, lückenloses ASCII-Zell-Koordinatensystem übersetzt.

| ID | Arbeitspaket | Inhalt & Ergebnisse |
| :--- | :--- | :--- |
| **WP-1.1** | Display-Fingerprint & Main-Heuristik | Auslesen von `CGDirectDisplayID` / EDID-Metadaten, Erkennung des Primär-Monitors + Persistenz-Hook für Setup-spezifische Main-Monitor-Overrides. |
| **WP-1.2** | Globales Zell-Mapping | Umrechnung beliebiger `NSScreen`-Frames (inkl. negativem Offset für Monitore links/unten sowie gemischter Retina-Skalierung) in ein normiertes globales ASCII-Zellgitter + Format-Klassifikation (MacBook, 16:9, 9:16, Ultrawide). |
| **WP-1.3** | Hotplug-Debouncer | Entprellter Observer (~250 ms Fenster) auf `NSApplication.didChangeScreenParametersNotification`, damit beim Anstecken eines Multi-Monitor-Docks genau ein sauberer Topologie-Snapshot entsteht. |

* **Definition of Done (M1):** Unit-Tests verifizieren mindestens 10 realistische Single-, Dual- und Triple-Monitor-Anordnungen (oben/unten/links/rechts/versetzt/9:16/Ultrawide).

---

## M2 – Anime-zu-ASCII & Richtungsabhängige Szenen-Erweiterung (`ASCIICore` & `SceneSynthesis`)
**Zwischenziel:** Ein einzelnes Anime-Bild wird komplett headless in ein scharfes Multi-Monitor-ASCII-Bild umgewandelt – Hauptmotiv zentral auf dem Main-Monitor, kontextpassende Erweiterung (Himmel nach oben, Boden/Wasser nach unten, Horizont zur Seite) auf Rändern und Nachbar-Monitoren. Über `wallpaper-preview` direkt als PNG prüfbar.

| ID | Arbeitspaket | Inhalt & Ergebnisse |
| :--- | :--- | :--- |
| **WP-2.1** | `ffmpeg`-Clip-Import & Cache | Einmaliger Import beliebiger Videos (`.webm` AV1/VP9, `.mp4`, `.mov`, `.mkv`) & Bilder über `ffmpeg` in einen persistenten, kompakten Arbeits-Cache (`~640×360` @ 15–20 FPS) statt Live-4K-Decoding. |
| **WP-2.2** | `ClipAnalyzer` (`AmbientProfile`) | Rein mathematische Analyse beim Import (ohne KI): extrahiert Base-/Glow-Farben, 4-Kanten-Profile, Bewegungsrichtung (Optical Flow) sowie Partikel- vs. Nebel-Charakteristik als wiederverwendbares `AmbientProfile.json`. |
| **WP-2.3** | Anime-ASCII-Konverter & variable Dichte | Luminanz-Sampling + Sobel-Kantenerkennung (`/`, `\`, `|`, `_`) mit frei skalierbarer Symbol-Auflösung (Zellen pro Bildschirm) für alle 4 Formate. |
| **WP-2.4** | Focal-Framing & Erweiterung | Seitenverhältnistreue Platzierung auf dem Main-Monitor + nahtloser Übergang in die richtungsabhängige Erweiterung für Ultrawide, 9:16 und Nachbar-Monitore. |
| **WP-2.5** | Headless Preview-CLI | Kommandozeilen-Tool `swift run wallpaper-preview --clip vids/zoro.webm --preset triple-mixed --cols 180 --out preview.png` zur schnellen visuellen Kontrolle ohne Desktop-Eingriff. |
| **WP-2.6** | Algorithmen-Vergleich (Bild & Video, ohne KI) | Systematischer Vergleich rein mathematischer Erweiterungsverfahren über alle 4 Formate & Nachbar-Monitore hinweg – sowohl für **Standbilder** als auch für **Video-Loops** (zeitliche Kohärenz / kein Flackern):<br>1. **Directional Image Quilting** (Efros-Freeman, inkl. fixierter Patch-Map für flackerfreie Videos)<br>2. **Wave Function Collapse (WFC)** (Overlapping Tile-Modell auf quantisiertem ASCII-Grid)<br>3. **Edge-Guided Procedural Synthesis** (1D-Kantenprofil + richtungsabhängiges fBm/Noise)<br>4. **Damped Mirror-Warp + Noise-Breakup** (gedämpfte, aufgebrochene Spiegelung – bes. für Wasser/Boden & Videos)<br>5. **Reverse Seam Carving** (inhaltsbewusstes Strecken energiearmer Zonen für 16:9 ↔ 21:9/16:10)<br>Ausgabe als Vergleichs-Sheet (`--compare-all`) inkl. Laufzeit-, Nahtfehler- und Flacker-Bewertung zur Festlegung der Standard-Strategie für M3. |

* **Definition of Done (M2):** `wallpaper-preview` generiert für alle 4 Formate sowie für ein 3-Monitor-Layout (inkl. Monitor unterhalb & Hochkant-Monitor seitlich) nahtlose Previews in **< 150 ms**, und ein dokumentierter Algorithmen-Vergleich (`WP-2.6`) bestimmt die beste rein algorithmische Strategie getrennt für Standbilder und Video-Loops.

---

## M3 – Native Desktop-Fenster & Metal Live-Renderer (`MetalRenderer`)
**Zwischenziel:** Das synthetisierte Multi-Monitor-ASCII-Bild läuft live als klick-durchlässiges macOS-Desktop-Wallpaper auf allen aktiven Monitoren, inklusive GPU-basierter Ambient-Animation.

| ID | Arbeitspaket | Inhalt & Ergebnisse |
| :--- | :--- | :--- |
| **WP-3.1** | Desktop-Window-Manager | Verwaltung je eines rahmenlosen Desktop-`NSWindow` pro `NSScreen` (hinter Desktop-Icons, über alle Spaces stationär, sauberes Auf-/Abbauen bei Monitor-Hotplug). |
| **WP-3.2** | Glyph-Atlas & Live-ASCII-Shader | Vorberechneter CoreText-Monospace-Texturatlas + Metal-Fragment-Shader, der die kompakten Cache-Frames in **beliebiger live einstellbarer ASCII-Auflösung** Retina-scharf rendert. |
| **WP-3.3** | Generischer Ambient-Shader (Nebenmonitore) | 100 % GPU-basierte, ruhige Bewegung auf Nebenmonitoren & Format-Rändern: Curl-Noise-Flow-Field + sanfte Drift-Partikel, vollständig gesteuert durch das automatisch extrahierte `AmbientProfile` aus `WP-2.2`. |
| **WP-3.4** | Nahtlose Loop-Wiedergabe | Ruckelfreier, akkuschonender Playback-Controller für die persistent gecachten Clip-Loops (inkl. optionalem Crossfade am Loop-Punkt für nicht-perfekte Clips). |

* **Definition of Done (M3):** Live-Wallpaper läuft ruckelfrei über 1–3 Monitore, übersteht An-/Abstecken von Bildschirmen ohne Flackern oder Fenster-Leaks.

---

## M4 – PowerGuard & Setup-Caching (`PowerGuard`)
**Zwischenziel:** Akkuverbrauch mindestens auf Niveau von Wallspace (bzw. darunter bei verdeckten Bildschirmen) und verzögerungsfreier Wechsel zwischen bekannten Monitor-Setups.

| ID | Arbeitspaket | Inhalt & Ergebnisse |
| :--- | :--- | :--- |
| **WP-4.1** | Per-Monitor Occlusion-Check | Leichtgewichtige Prüfung via `CGWindowListCopyWindowInfo` (z. B. alle 2 s + bei App-/Space-Wechsel), ob ein Monitor zu ≥ 95 % verdeckt oder im macOS-Fullscreen-Modus ist → pausiert genau diesen Display-Renderpass. |
| **WP-4.2** | Power- & Sleep-Scheduler | Anbindung an `IOPSCopyPowerSourcesInfo` (AC vs. Akku), `NSProcessInfoPowerStateDidChange` (Low Power Mode → 0 FPS Standbild) sowie Screen-Lock/Display-Sleep-Notifications (0 Wakeups). |
| **WP-4.3** | Topologie-Synthese-Cache | LRU-Cache für berechnete `ASCIIBuffer2D`-Layouts pro `(MotivHash + TopologyFingerprint)` für sofortiges Umschalten an bekannten Docks. |

* **Definition of Done (M4):** Messprotokoll bestätigt 0 GPU-Frames bei verdeckten Screens/Lockscreen und minimalen *Energy Impact* im Akkubetrieb.

---

## M5 – Menüleisten-App & Alltags-Workflow (`WallpaperApp`)
**Zwischenziel:** Fertige, unaufdringliche macOS Menu-Bar-App ohne Dock-Icon für den täglichen Einsatz.

| ID | Arbeitspaket | Inhalt & Ergebnisse |
| :--- | :--- | :--- |
| **WP-5.1** | Menu-Bar-UI & Topologie-Minimap | Kleines Popover in der Menüleiste: zeigt erkannte Monitore schematisch an, erlaubt Drag & Drop für ein neues Anime-Bild/Video und optionales Anklicken eines Monitors als „Main für dieses Setup“. |
| **WP-5.2** | Stil-, Dichte- & Performance-Regler | **Live-Slider für ASCII-Auflösung (Symbole pro Bildschirm)**, Outline-Stärke, Ambient-Intensität auf Nebenmonitoren sowie Akku-Modus. |
| **WP-5.3** | Eingebautes Preset & Autostart | Mitgeliefertes Default-Motiv zum sofortigen Start + Persistenz der Einstellungen + optionaler *Launch at Login* (`SMAppService`). |

* **Definition of Done (M5):** Eigenständig startbares `.app`-Bundle, alle Einstellungen bleiben über Neustarts und Monitor-Wechsel hinweg erhalten.
