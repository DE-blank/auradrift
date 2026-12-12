# Test-, Simulations- & Benchmark-Strategie

Da im Alltag bis zu ~10 verschiedene Monitore in wechselnden Kombinationen zum Einsatz kommen, darf die Qualitätssicherung nicht davon abhängen, physisch Kabel umzustecken. Daher setzen wir auf eine **dreistufige Testpyramide**:

---

## 1. Automatisierte Unit- & Simulations-Tests (`swift test`)

### 1.1 Topologie-Matrix (`DisplayTopologyTests`)
Simuliert `ScreenDescriptor`-Arrays für reale Arbeitsplatz-Szenarien und prüft Main-Monitor-Auswahl, Format-Klassifikation und Zell-Koordinaten:
* **Einzel-Setups (alle 4 Zielformate):**
  * MacBook Built-in (`1512×982 pt @ 2x`, ~16:10)
  * Standard 16:9 (`2560×1440 pt @ 2x` & `1920×1080 pt @ 1x`)
  * Portrait 9:16 (`1440×2560 pt @ 2x`)
  * Ultrawide 21:9 (`3440×1440 pt @ 1x`) & Super-Ultrawide 32:9 (`5120×1440 pt @ 1x`)
* **Multi-Monitor-Nachbarschaften:**
  * *Vertikal gestapelt:* Ultrawide oben (`Main`) + MacBook mittig darunter → unterer Monitor muss exakt an die untere Zellkante anschließen.
  * *Asymmetrisches 3er-Setup:* 16:9 Mitte (`Main`) + 9:16 Hochkant links (nach unten versetzt) + MacBook rechts.
  * *Gemischte DPI:* Retina (`2x`) neben Non-Retina (`1x`) → logische Zeichengröße bleibt konsistent, Pixel-Buffer skaliert korrekt.
* **Hotplug-Fuzzing:**
  * 20 rasche Topologie-Events innerhalb von 500 ms (simulierter Dock-Handshake) dürfen exakt **einen** stabilen Layout-Rebuild auslösen.

### 1.2 ASCII-Mapping & Synthese-Qualität (`ASCIICoreTests` & `SceneSynthesisTests`)
* **Kontur-Erkennung (Anime-Linien):** Synthetische Testgrafiken mit diagonalen (`45°`, `135°`), vertikalen und horizontalen Kanten müssen mit ≥ 85 % Trefferquote auf die passenden Struktur-Glyphen (`/`, `\`, `|`, `-`) abgebildet werden.
* **Naht-Kontinuität (Seam Error):** An der Übergangskante zwischen Main-Monitor und erweitertem Nachbar-Monitor (sowie zwischen Quilting-Patches) darf die mittlere Farb-/Luminanz-Abweichung keinen harten Sprung aufweisen (`ΔL < Grenzwert`).
* **Richtungs-Treue:** Bei einem Testbild mit hellem blauen Himmel oben und dunklem Asphalt unten muss ein virtuell *oberhalb* platzierter Monitor die obere Farbpalette fortführen und ein *unterhalb* platzierter Monitor die untere.
* **Determinismus & Speed-Budget:**
  * Gleicher Seed + gleiches Motiv + gleiche Topologie = identischer `ASCIIBuffer2D`.
  * Synthese eines kompletten 3-Monitor-Setups muss auf Apple Silicon **< 150 ms** abgeschlossen sein.

### 1.3 PowerGuard State-Machine (`PowerGuardTests`)
Tabellengetriebene Tests aller Zustands-Kombinationen ohne echte System-Abhängigkeiten:

| Stromquelle | Low Power Mode | Screen Locked / Sleep | Monitor verdeckt (≥ 95 %) | Erwartete FPS (dieser Monitor) |
| :--- | :--- | :--- | :--- | :--- |
| Netzteil (AC) | Aus | Nein | Nein | **20 FPS** |
| Akku | Aus | Nein | Nein | **12 FPS** |
| Akku / AC | **Ein** | Nein | Nein | **0 FPS** *(1× statisches Frame)* |
| Akku / AC | Aus | Nein | **Ja** (z. B. Vollbild-Browser) | **0 FPS** *(andere freie Monitore laufen weiter)* |
| Akku / AC | Beliebig | **Ja** | Beliebig | **0 FPS** *(Scheduler komplett gestoppt)* |

---

## 2. Visuelle Snapshot-Prüfung (über `wallpaper-preview` ab M2)

Bevor überhaupt ein echtes Desktop-Fenster geöffnet wird, rendert das CLI-Tool komplette Multi-Monitor-Szenen inklusive Monitor-Rahmen-Overlay als PNG:
* Visueller Check von 3–4 typischen Anime-Motiven (Nacht-Skyline, Natur/Himmel, Charakter-Nahaufnahme mit starkem Kontrast) jeweils auf einem kombinierten Testbogen mit allen 4 Formaten + 3-Monitor-Anordnung.

---

## 3. System- & Akku-Abnahme auf macOS (ab M3/M4)

Vor Abschluss von M4 wird die App direkt gegen **Wallspace** unter identischen Bedingungen (gleiche Monitor-Anzahl, 10 Minuten Laufzeit) gemessen:

1. **Energie- & Ressourcen-Budgets (Apple Silicon):**
   * **RAM (Resident):** < 50 MB bei 3 aktiven Monitoren (dank geteiltem Glyph-Atlas & kompaktem Cell-Buffer).
   * **CPU-Last im laufenden Betrieb:** < 1.0 % im Durchschnitt.
   * **GPU Frame-Time:** < 1.5 ms pro Frame.
   * **Verdeckter Arbeitsalltag (IDE/Browser maximiert auf allen Screens):** 0.0 % CPU, 0 GPU-Frames/s.
   * **Ruhezustand / gesperrter Mac:** 0 Idle-Wakeups durch die App (geprüft via Aktivitätsanzeige / `powermetrics`).
2. **Stabilitätstest im Alltag:**
   * Mehrfacher Wechsel zwischen Clamshell-Mode (MacBook zugeklappt am Dock), aufgeklapptem Multi-Monitor-Betrieb und reinem MacBook-Betrieb ohne verwaiste `NSWindow`-Instanzen oder verschobene Koordinaten.
