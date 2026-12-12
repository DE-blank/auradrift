# Roadmap: Vertical-Slice-Meilensteine & Arbeitspakete

Statt erst monatelang abstrakte Module zu bauen, starten wir mit einem **funktionierenden 1-Monitor-Durchstich (M1)**, um Bildqualität, Metal-ASCII-Shader, Hardware-Video-Decoding und `NSWindow.occlusionState` sofort auf echter Hardware zu verifizieren. Danach folgen Multi-Monitor/Ambient (M2) und PowerGuard/Menüleisten-App (M3).

```mermaid
flowchart LR
    M1["M1: 1-Monitor-Durchstich\n(AVFoundation + Metal ASCII + Desktop-Window)"] --> M2["M2: Multi-Monitor-Topologie\n& lebendige Nebenmonitore"]
    M2 --> M3["M3: PowerGuard,\nMenüleisten-App & Feinschliff"]
```

---

## M1 – 1-Monitor-Durchstich (Vertical Slice)
**Zwischenziel:** Ein vorbereitetes `.mp4` (H.264/HEVC) läuft live als scharfes, farbiges Kontur-ASCII-Wallpaper auf dem Desktop eines Monitors – inklusive testbarer ASCII-Auflösung und erster Energie-/Occlusion-Messung.

| ID | Arbeitspaket | Inhalt & Ergebnisse |
| :--- | :--- | :--- |
| **WP-1.1** | SwiftPM Fundament | `Package.swift` (macOS 14+, pragmatischer Swift-5-Language-Mode) mit sauberer Modul-Struktur und lauffähiger Executable. |
| **WP-1.2** | Hardware-Video-Feed | `AVPlayer` + `AVPlayerItemVideoOutput` + `CVMetalTextureCache` (Zero-Copy) für nahtlose `.mp4`/`.mov`-Loops (H.264/HEVC) sowie statische Bilder (`.png`/`.jpg`). |
| **WP-1.3** | Glyph-Atlas & Metal ASCII-Shader | CoreText-Monospace-Atlas + Metal-Fragment-Shader mit Sobel-Kantenerkennung (`/`, `\`, `|`, `_`), Originalfarben und **live skalierbarer Symbol-Dichte** (`cellSizePt`). |
| **WP-1.4** | Desktop-`NSWindow` & DisplayLink | Rahmenloses, klick-durchlässiges Desktop-Fenster (`CGWindowLevelForKey(.desktopWindow)`, alle Spaces) angetrieben über `NSScreen.displayLink` (15–20 FPS). |
| **WP-1.5** | Occlusion- & Energie-Spike | Praktischer Test von `NSWindow.didChangeOcclusionStateNotification` auf Desktop-Level + erster Vergleich von RAM/CPU/Energy Impact gegen Wallspace. |

* **Definition of Done (M1):** Ein konvertierter Clip aus `vids/` läuft sichtbar als flüssiges, scharfes ASCII-Wallpaper auf dem Desktop, reagiert auf Änderung der ASCII-Auflösung und liegt im Energie-Check im Zielkorridor.

---

## M2 – Multi-Monitor-Topologie & lebendige Nebenmonitore
**Zwischenziel:** Automatische Erkennung beliebiger 1–3-Monitor-Setups (MacBook, 16:9, 9:16, Ultrawide), Hauptmotiv zentral auf dem macOS-Main-Monitor (mit Switch-Option) und generisch animierte, ruhige ASCII-Hintergründe auf allen Nebenmonitoren.

| ID | Arbeitspaket | Inhalt & Ergebnisse |
| :--- | :--- | :--- |
| **WP-2.1** | `DisplayTopology` & Main-Heuristik | EDID/Display-Fingerprinting, Standard = macOS-Primärbildschirm (`NSScreen.screens.first`) + Override-Store pro Setup, Format-Klassifikation (4 Formate), globales Top-Down-Koordinatensystem & Hotplug-Debouncer (~250 ms) inkl. Unit-Tests. |
| **WP-2.2** | `ClipAnalysis` (`AmbientProfile`) | Einmalige, rein mathematische Analyse beim Laden eines Clips (ohne KI): extrahiert Base-/Glow-Farben, 4-Kanten-Profile, dominante Bewegungsrichtung (Block-Flow) und Partikel- vs. Nebel-Gewichtung. |
| **WP-2.3** | Generischer Ambient-Shader | GPU-Shader für Format-Ränder (Ultrawide/9:16) und Nebenmonitore: langsames Curl-Noise-Flow-Field + ruhige Drift-Partikel in der extrahierten Akzentfarbe, nahtlos an der jeweiligen Kante des Main-Monitors ausgerichtet. |
| **WP-2.4** | Multi-Window-Synchronisation | Dynamisches Auf-/Abbauen der Desktop-Fenster bei Monitor-Hotplug (1–3 Screens), geteilter `MTLDevice`/Glyph-Atlas, konsistente logische Zeichengröße über gemischte Retina-/Non-Retina-Displays. |

* **Definition of Done (M2):** Unit-Tests decken alle 4 Formate und Multi-Monitor-Kombis ab; Umstecken zwischen 1, 2 und 3 Monitoren funktioniert ohne Fenster-Leaks und die Nebenmonitore zeigen automatisch passende, ruhige Bewegung.

---

## M3 – PowerGuard, Menüleisten-App & Alltagstauglichkeit
**Zwischenziel:** Unaufdringliche macOS Menu-Bar-App ohne Dock-Icon für den täglichen Einsatz mit verifiziertem Akku-Schutz.

| ID | Arbeitspaket | Inhalt & Ergebnisse |
| :--- | :--- | :--- |
| **WP-3.1** | `PowerGuard` & State-Machine | Per-Monitor-Pause bei Verdeckung (`occlusionState` bzw. event-basierter Fallback), AC (20 FPS) vs. Akku (12 FPS), Low Power Mode (0 FPS Standbild), Display-Sleep/Lockscreen (0 Wakeups) inkl. Unit-Tests. |
| **WP-3.2** | Menu-Bar-UI & Topologie-Switch | `LSUIElement`-App mit Popover: Drag & Drop für `.mp4`/`.mov`/`.png`/`.jpg`, schematische Anzeige der erkannten Monitore + Klick zum Wechseln des Main-Monitors für das aktuelle Setup. |
| **WP-3.3** | Live-Regler & Prozedurales Default-Motiv | **Live-Slider für ASCII-Auflösung (Symbole pro Bildschirm)**, Outline-Stärke, Ambient-Intensität auf Nebenmonitoren, eigenes rein prozedurales Default-Motiv (ohne fremde Videos) + Persistenz & *Launch at Login* (`SMAppService`). |

* **Definition of Done (M3):** Eigenständige Menu-Bar-App für den Alltag; 10-Minuten-Messung im Vergleich zu Wallspace bestätigt niedrigen *Energy Impact* und 0 GPU-Frames bei verdeckten Screens / Lockscreen.

---

## Optionales Backlog (nur bei Bedarf nach M3)
* **Zweiter Ambient-Modus (*Damped Mirror-Warp*):** Für zukünftige Clips mit hellem/farbigem Hintergrund (z. B. Himmel, Wasser, Stadt-Skyline) statt dunklem Anime-Stil.
* **In-App Crossfade-Loop-Option:** Sanftes Überblenden am Clip-Ende im Shader, falls ein Video nicht nahtlos geschnitten ist.
