# Test-, Simulations- & Benchmark-Strategie

Da im Alltag bis zu ~10 verschiedene Monitore in wechselnden Kombinationen genutzt werden, kombinieren wir **headless Unit-Tests** für Topologie, Analyse und Stromspar-Logik mit einem **frühen Hardware-Check direkt ab M1**.

---

## 1. Automatisierte Unit- & Simulations-Tests (`swift test`)

### 1.1 Topologie-Matrix (`DisplayTopologyTests`, ab M2)
Simuliert `DisplayDescriptor`-Arrays ohne physische Monitore und prüft Main-Auswahl, Format-Klassifikation und relative Nachbarschaft:
* **Einzel-Setups (alle 4 Zielformate):**
  * MacBook Built-in (`1512×982 pt @ 2x`, ~16:10)
  * Standard 16:9 (`2560×1440 pt @ 2x` & `1920×1080 pt @ 1x`)
  * Portrait 9:16 (`1440×2560 pt @ 2x`)
  * Ultrawide 21:9 (`3440×1440 pt @ 1x`) & Super-Ultrawide 32:9 (`5120×1440 pt @ 1x`)
* **Multi-Monitor-Nachbarschaften:**
  * *Vertikal gestapelt:* Ultrawide oben (`Main`) + MacBook mittig darunter → unterer Monitor schließt exakt an die untere Kante an.
  * *Asymmetrisches 3er-Setup:* 16:9 Mitte (`Main`) + 9:16 Hochkant links (versetzt) + MacBook rechts.
  * *Gemischte DPI:* Retina (`2x`) neben Non-Retina (`1x`) → konsistente logische Zeichengröße.
  * *Main-Override:* Nutzer-Override für Setup A beeinflusst Setup B nicht.
* **Hotplug-Fuzzing:**
  * 20 rasche Topologie-Events innerhalb von 500 ms (simulierter Dock-Handshake) lösen exakt **einen** stabilen Layout-Rebuild aus.

### 1.2 Clip-Analyse (`ClipAnalysisTests`, ab M2)
Prüft mit synthetischen Testframes (ohne echte YouTube-Videos im Repo):
* **Akzentfarben-Erkennung:** Dunkles Testbild mit rotem / goldenem / grünem Glow-Bereich liefert die erwartete dominante Akzentfarbe im `AmbientProfile`.
* **Bewegungsrichtung:** Synthetische 5-Frame-Sequenz mit nach oben wandernden Punkten erkennt einen aufwärts gerichteten Flow-Vektor (und analog für abwärts/seitlich).
* **4-Kanten-Profil:** Testbild mit blauem oberen Rand und dunklem unteren Rand erzeugt klar getrennte Top-/Bottom-Kantenprofile.

### 1.3 PowerGuard State-Machine (`PowerGuardTests`, ab M3)
Tabellengetriebene Tests aller Zustands-Kombinationen:

| Stromquelle | Low Power Mode | Screen Locked / Sleep | Monitor verdeckt | Erwartete FPS (dieser Monitor) |
| :--- | :--- | :--- | :--- | :--- |
| Netzteil (AC) | Aus | Nein | Nein | **20 FPS** |
| Akku | Aus | Nein | Nein | **12 FPS** |
| Akku / AC | **Ein** | Nein | Nein | **0 FPS** *(statisches Frame)* |
| Akku / AC | Aus | Nein | **Ja** (z. B. Vollbild-App) | **0 FPS** *(freie Monitore laufen weiter)* |
| Akku / AC | Beliebig | **Ja** | Beliebig | **0 FPS** *(DisplayLink gestoppt)* |

### 1.4 Lock-Screen-Policy, Shared Store & Offscreen-Snapshots
* **`PowerGuardTests` (`LockScreenPowerPolicy`):** Prüft alle Kombinationen aus `LockScreenMode` (`off`, `staticOnly`, `liveOnACStaticOnBattery`, `alwaysLive`) × `PowerSource` (`ac`, `battery`) × `isLowPowerModeEnabled`.
* **`LockScreenSupportTests`:** Prüft `LockScreenState` JSON-Roundtrips (inkl. `AmbientProfile`, `ColorAdjustment` und Display-Dimensionen), Clip-Staging via Hardlink/Copy inkl. Aufräumen älterer Clips sowie Snapshot-Pruning.
* **`MetalRendererTests` (`OffscreenSnapshotRenderer`):** Rendert sowohl `.main`- als auch `.ambient`-Frames auf realer Metal-GPU in PNG-Dateien und verifiziert per `CGImageSource` die exakte Zielauflösung.

---

## 2. Frühe Hardware- & Energie-Abnahme auf macOS (ab M1, final in M3)

Bereits am Ende von **M1** (1-Monitor-Durchstich) und abschließend in **M3** (3 Monitore) wird gegen **Wallspace** unter identischen Bedingungen gemessen:

1. **Realistische Ressourcen-Budgets (Apple Silicon):**
   * **RAM (Resident):** < 60 MB auf 1 Monitor, **< 80–100 MB** bei 3 aktiven Monitoren (AppKit + Metal + HW-Video-Buffer).
   * **CPU-Last im laufenden Betrieb:** **< 1–2 %** im Durchschnitt (via `NSScreen.displayLink`).
   * **GPU Frame-Time:** < 1.5 ms pro Frame.
   * **Verdeckter Arbeitsalltag (Vollbild/maximierte Apps auf allen Screens):** **0 GPU-Frames/s**, praktisch 0 % CPU.
   * **Ruhezustand / gesperrter Mac:** **0 Wakeups/s** (geprüft über Aktivitätsanzeige / `powermetrics`).
2. **Alltags- & Hotplug-Stabilität:**
   * Mehrfacher Wechsel zwischen Clamshell-Mode, Multi-Monitor-Dock und MacBook-only ohne verwaiste `NSWindow`-Instanzen, Memory-Leaks oder verschobene Koordinaten.
