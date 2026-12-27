<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/logo-dark.png">
  <img src="docs/logo-light.png" alt="floosh" height="72">
</picture>

Mini-Menüleisten-App für macOS: zeigt den aktuellen Datendurchsatz von drei Gruppen —
**Intern** (interne Laufwerke), **Extern** (USB/Thunderbolt-Laufwerke) und **Netzwerk**
(physische Interfaces, Down/Up) — plus **System**: CPU- & GPU-Auslastung,
Die-Temperaturen und Lüftersteuerung (manuell oder per Temperaturkurve).
Liquid-Glass-Dropdown mit Live-Diagrammen, Spitzenwerten und Geräteliste in
drei Kachelgrößen. Logo: der floosh-Doppel-Blitz (SVG-Quelle in
`Logo & Icon Source/`, als Vektorpfade eingebettet in `BrandLogos.swift`,
zusammen mit der JRN.digital-Wortmarke aus `jrn Logo Source/`).

- SwiftUI · eigener `NSStatusItem` (`MenuBarWindow.swift`) · Liquid Glass (`glassEffect`) · Swift Charts
- Messung: IOKit `IOBlockStorageDriver`-Statistiken (Laufwerke, Klassifizierung über
  `Physical Interconnect Location` am Eltern-`IOBlockStorageDevice`) und
  `sysctl NET_RT_IFLIST2` (Netzwerk). Raten aus Zähler-Deltas, kein Root nötig.
- System-Karte: CPU-Auslastung (`host_processor_info`), GPU-Auslastung
  (`IOAccelerator` → `Device Utilization %`), Temperaturen aus dem SMC
  (`Tp*` = CPU, `Tg*` = GPU; pro physischem Sensor nur der Basis-Key der
  Dreiergruppe, die übrigen sind Kalibrier-Offsets), Lüfter über `F#Ac/Mn/Mx/Tg/Md`.
- Lüftersteuerung Auto/Manuell/Kurve: Manuell = Schieberegler 0–100 % (zwischen
  Min- und Max-RPM) plus zwei Drehzahl-Favoriten (Rechtsklick auf den Knopf
  speichert den aktuellen Regler-Wert). Kurve = Stützpunkte °C → % (linear
  interpoliert, Sensor CPU / GPU / Höchste), die App wertet sie bei jeder
  Messrunde aus und schickt dem Helper nur geänderte Zielwerte; die Temperatur
  wird asymmetrisch geglättet (schnell hoch, langsam zurück), damit nichts
  flattert. Der Kurven-Modus überlebt als einziger einen Neustart. SMC-Schreiben
  braucht Root → `FlooshFanHelper` als LaunchDaemon im Bundle
  (`SMAppService.daemon`, einmalige Freigabe unter Anmeldeobjekte, App muss
  dafür in `/Applications` liegen); der Helper kennt keine Kurve und bleibt die
  minimale Root-Komponente. Sicherheitsnetz: ohne Lebenszeichen der App stellt er nach
  3 Minuten selbstständig auf Automatik zurück — auch nach einem eigenen
  Neustart (Merkdatei in `/var/run`); auch beim Beenden der App wird die
  Regelung zurückgegeben. Die Logik liegt in `FanControlCore.swift` (Helper)
  und `FanSafety.swift` (App), beide mit Tests.
  **`SMAppService.status` allein taugt nicht als Prüfung:** `register()`
  hinterlegt beim Daemon eine Startbedingung auf den cdhash der Helper-Binary;
  passt die nicht mehr, lehnt launchd den Start mit `EX_CONFIG` ab, während
  der Status weiter `.enabled` meldet. floosh spricht den Helfer beim Start
  deshalb wirklich an und bietet bei Schweigen eine Neuregistrierung an —
  die zwischen `unregister()` und `register()` eine Pause braucht, sonst
  scheitert das Anmelden mit „Operation not permitted" und es ist gar nichts
  mehr registriert.
- Menüleisten-Label: nur Symbol / eine Zeile / zwei Zeilen, Symbol-Stil Outline /
  Gefüllt / Farbig (Gruppenfarbe), Werte beide / nur Lesen / nur Schreiben.
  Zusätze: CPU & GPU zweizeilig als Prozentzahl oder Mini-Balken, Temperatur
  und/oder Lüfterdrehzahl, Sparkline der letzten 30 s, „Werte nur bei
  Aktivität" (unter 100 KB/s nur das Symbol), Zahlen in Gruppenfarbe. Alles
  als `NSImage` gerendert — MenuBarExtra stellt mehrzeilige SwiftUI-Labels
  nicht dar und erzwingt sonst Template-Rendering.
- Gruppe wählen: Klick auf eine Karte im Dropdown; die aktive Karte wird per
  Rahmen, dezenter Tönung oder kräftig markiert (einstellbar). Anordnung:
  **Liste** (alles untereinander), **Geteilt** (Intern und Extern als zwei
  Quadrate nebeneinander — spart rund 190 pt Höhe, gleiche Fensterbreite) oder
  **Raster** (alle Karten paarweise, doppelte Breite). Die Zeilenaufteilung
  liegt in `DashboardCard.rows(_:layout:)` und gilt für Dropdown und Panel;
  halbbreite Karten rendern kompakt (Werte unter dem Titel, kein Geräte-Teil).
- Erscheinungsbild: Bis 1.6 hatte nur jede Karte Glas — zwischen den Karten
  schien der Schreibtisch durch. Dahinter liegt jetzt eine durchgehende
  Trägerfläche (Regler „Fläche"), dazu eine optionale Füllung hinter jeder
  Karte (Regler „Kacheln"). Beide Ebenen sitzen zwischen Glas und Inhalt, damit
  Beschriftungen scharf bleiben — anders als die Panel-Deckkraft, die über
  `alphaValue` das ganze Fenster blass macht. Die Reihenfolge der Karten ist
  frei einstellbar und gilt für Dropdown und Panel gemeinsam.
- Werkzeuge in der System-Karte: **Wachhalten** hält über eine `IOPMAssertion`
  den Bildschirm wach (wie `caffeinate`, ohne Prozess) — wahlweise ohne Ende
  oder mit Zeitgrenze, nicht über Neustarts gespeichert und beim Beenden
  aufgehoben. **Reinigen** legt schwarze Fenster über alle Bildschirme, die
  Klicks und Tasten schlucken; Escape beendet sofort, zusätzlich läuft ein
  Countdown. Die Fenster sind eine `NSWindow`-Unterklasse mit
  `canBecomeKey = true`, weil rahmenlose Fenster sonst keine Tastatur bekommen
  und der Modus zur Falle würde. Systemweite Kürzel (⌘-Tab, Lautstärke) fängt
  macOS vor jeder App ab — die bleiben aktiv.
- Kurzbefehle-Karte (`ShortcutsCard.swift`): ausgewählte Kurzbefehle als Knöpfe,
  ausgeführt über `/usr/bin/shortcuts` im Hintergrund. Das URL-Schema
  `shortcuts://run-shortcut` wäre der falsche Weg — es holt die Kurzbefehle-App
  nach vorn. Gelöschte Kurzbefehle fallen beim Einlesen aus der Auswahl.
- Einstellungen in eigenem Fenster (⌘, / Zahnrad) mit Tabs **Anzeige · Messung ·
  Lüfter · Panel · Werkzeuge · Allgemein** (620 pt breit — mit sechs Tabs klappt
  macOS die Leiste sonst in ein Überlaufmenü): Stil, Symbol, Einheit MB/s / Mbit/s, Menüleisten-Zusätze,
  Anordnung, Kachelgröße Klein/Mittel/Groß, Markierung der aktiven Kachel,
  Intervall 0,5–2 s, Diagramm-Fenster 30–120 s, Quellen-Toggles,
  Lüfterkurven-Editor (Sensor, bis zu 8 Stützpunkte, Live-Marker),
  Lüfter-Favoriten & Helper-Status, Ablage samt Fangstreifen, Trägerfläche und
  Kachel-Reihenfolge, Wachhalten, Reinigen, Kurzbefehl-Auswahl, Login-Start
  (`SMAppService`), Update-Check.
- Desktop-Panel (`DesktopPanel.swift`): rahmenloses, transparentes `NSPanel`
  mit denselben Karten — auf Desktop-Ebene (`desktopIconWindow − 1`, hinter
  allen Fenstern, auf allen Schreibtischen) oder `.floating`. Ecke + Randabstand,
  Deckkraft, Liste/Raster, Kartenauswahl, Ziel-Bildschirm; Fenstergröße folgt
  dem SwiftUI-Inhalt (`sizingOptions = .preferredContentSize`), danach wird
  an der Ecke neu ausgerichtet. Schalter im Dropdown-Kopf und Tab **Panel**.
- Menüleiste (`MenuBarWindow.swift`): eigener `NSStatusItem` statt `MenuBarExtra`.
  Nötig fürs Ziehen — das Fenster von `MenuBarExtra` schließt sich, sobald eine
  andere App aktiv wird, und es gibt seinen Statusknopf nicht heraus. Eine
  unsichtbare `StatusDropView` über dem Knopf nimmt Klicks und Datei-Drags an
  und klappt das Fenster beim Darüberziehen auf (Spring-Loading); das Fenster
  ist ein `NSPanel` (`.nonactivatingPanel`, Level `.popUpMenu`), das per Klick
  daneben, Escape oder erneutem Klick schließt. Auch das Einstellungsfenster
  gehört der App (`SettingsWindowController`, 880 × 640 pt, merkt sich die
  Größe). Der Start läuft über AppKit statt über eine SwiftUI-`App`: Deren
  `Settings`-Szene öffnete macOS 27 bei jedem Start von selbst. Die Kürzel
  (⌘C, ⌘V, ⌘W, ⌘,) kommen deshalb aus `MainMenu.swift`.
- Organizer Stufe 2 (`MenuBarItems.swift`, `HiddenItemsBar.swift`, 1.13):
  Symbole anderer Apps über `AXExtrasMenuBar` (Lage, `AXPress`), eigene Trenner
  per AX-Label gefunden (die Fensterlage der Status-Knöpfe stimmt unter macOS 27
  nicht). Einlesen: still ausklappen, Menüleisten-Streifen per
  `SCScreenshotManager` aufnehmen, Symbole ausschneiden, 2 min zwischenspeichern.
  Leiste als `NSPanel` unter dem Pfeil, Island-Tab „Menüleiste".
- Menüleisten-Organizer (`MenuBarOrganizer.swift`, 1.12): drei eigene
  `NSStatusItem`s (Pfeil, Trenner „versteckt", Trenner „immer versteckt"),
  angeordnet per ⌘-Ziehen, Positionen via `autosaveName`. Eingeklappt wird ein
  Trenner **genau** so breit wie der Platz bis zum linken Rand des
  Symbolbereichs (`auxiliaryTopRightArea` bzw. Bildschirmrand) — macOS 27
  blendet zu breite Symbole (die übliche Länge 10 000) einfach aus, statt die
  anderen wegzuschieben. Startpositionen beim ersten Einschalten über
  „NSStatusItem Preferred Position <Name>" (Abstand vom rechten Rand); macOS
  löscht den Wert beim `removeStatusItem`, `recreateStatusItem` stellt ihn wieder
  her. Offene Menüs erkennt die Fensterliste (Ebene `popUpMenuWindow`) ohne
  Bildschirmaufnahme-Recht. Dev-Hook `--organizer-demo`.
- Farben & Icons (`CardTheme.swift`, 1.11): `ThemeSlot` je Kachel-Familie mit
  Grundfarbe (Hex in `theme.color.*`) und Icon (`theme.icon.*`, `CardGlyph`:
  floosh-Logo, SF Symbol oder Streamline-Icon). Die Zweitfarbe (Schreiben, GPU,
  Upload) ist eine hellere Mischung der Grundfarbe (`blended`, läuft ab macOS 14).
- floosh-Island (`IslandWindow.swift`, `IslandView.swift`, `NowPlaying.swift`,
  1.10): randloses `NSPanel` über der Menüleiste (Level `mainMenu + 3`), oben
  mittig auf dem Bildschirm mit Notch (`auxiliaryTopLeft/RightArea`), sonst als
  Pille in der Menüleiste. Das Fenster hat die Größe der aufgeklappten Island,
  `ignoresMouseEvents` folgt der Zeigerposition (globale + lokale Monitore für
  `mouseMoved` — ohne Sonderrechte). Zustände Ruhe / Vorschau / Hinweis / offen,
  Datei-Drags über den `DragCatcher` (`islandListening`). Musik per AppleScript
  an Music/Spotify, nur wenn sie laufen. Dev-Hook
  `--shoot island [idle|peek|alert|expanded] [live|shelf|music|battery|tools]`.
- Akku-Kachel, Details (`PowerMonitor.swift`, `BatteryDetails.swift`): aufklappbar
  unter dem Ladestand. Verlauf der letzten 24 Stunden (`BatteryHistory.swift`,
  ein Punkt alle 2 min, Lücken bleiben Lücken), Akku-Temperatur, die drei Apps
  mit dem höchsten Prozessor-Verbrauch (`ri_energy_nj` aus `proc_pid_rusage`,
  ohne Root und daher nur eigene Prozesse, ohne Grafik und Bildschirm; Intel
  liefert 0) und Akkus von Maus, Tastatur, Kopfhörern
  (`IOPSCopyPowerSourcesByType`, nicht in den Headern, derselbe Weg wie
  `pmset -g accps`). Macs ohne Akku zeigen nur das Zubehör.
- Akku-Kachel (`BatterySampler.swift`, `BatteryCard.swift`, 1.9): eigener Akku.
  Liest `AppleSmartBattery` aus der IORegistry ohne Root — Netzteil-Nennleistung
  (`AdapterDetails.Watts`), Systemverbrauch (`PowerTelemetryData.SystemLoad`),
  Leistung in den Akku (`InstantAmperage` × `Voltage`), Zeiten, Zyklen; Zustand =
  `NominalChargeCapacity` / `DesignCapacity` (seit macOS 27 nur noch unter
  `BatteryData`). Farbe/Schimmer nach Ladetempo, Klartext-Hinweis bei langsamem
  Laden. `--demo-battery slow|fast|battery` zeigt erfundene Zustände für Bilder.
- Fenster frei (1.8): verschiebbar am floosh-Schriftzug (`WindowDragHandle`,
  `performDrag`; Doppelklick dockt wieder an — losgelöst schließt es nicht beim
  Klick daneben), 1–3 Spalten per Knopf im Kopf, Eck-Griffe oder Fensterrand
  (rastet ein). Die Größe setzt der Controller selbst (`applyContentSize`), nicht
  SwiftUI per `.preferredContentSize` — diese Rückkopplung hing unter macOS 27.2
  Beta in einer Endlosschleife. Die Höhe folgt immer dem Inhalt; passt er nicht
  auf den Bildschirm, nimmt floosh automatisch eine Spalte dazu (abschaltbar),
  sonst wird im `ScrollView` gescrollt. **Anordnen-Modus** (Raster-Knopf):
  Kacheln als Platzhalter ziehen (`draggable`/`dropDestination` mit
  `floosh-card:`-Text) und ausblenden; Extern optional nur bei angeschlossenem
  Laufwerk.
- Ablage (`FileShelf.swift`, `ShelfCard.swift`; Kachel ab Werk aus, Schalter
  unter Einstellungen → Anzeige, ein Datei-Drop blendet sie ein): Dateien kurz parken — als Karte
  im Dropdown und im Desktop-Panel. Hinein per Ziehen auf das Menüleisten-Symbol
  oder irgendwo ins Fenster (`dropDestination`), über die
  Dateiauswahl oder aus der Zwischenablage; heraus per `NSItemProvider(contentsOf:)`,
  also als echte Datei-Referenz in Finder und andere Apps. Vorschaubilder aus
  QuickLook (`QLThumbnailGenerator`, als PNG-Daten über die Isolationsgrenze),
  gespeichert werden Bookmarks — Umbenennen und Verschieben verlieren den Eintrag
  nicht, Gelöschtes wird orange markiert. Kopiert wird nichts, max. 20 Einträge.
- Fangstreifen (`DragCatcher.swift`): Sobald irgendwo im System Dateien gezogen
  werden, erscheint ein Ablegefeld an der gewählten Bildschirmkante — auf dem
  Bildschirm, auf dem der Zeiger gerade ist. Erkannt wird das ohne Event-Tap und
  ohne globalen Monitor (die bräuchten Bedienungshilfen bzw.
  Eingabeüberwachung), nämlich aus zwei freien Abfragen im Messtakt:
  `NSEvent.pressedMouseButtons` und dem Drag-Pasteboard. Ein Drag zählt nur,
  wenn dessen `changeCount` neuer ist als der beim letzten Loslassen gemerkte —
  sonst löst der Rest des vorigen Drags beim nächsten Mausklick erneut aus.
  Grund für den Streifen: Am oberen Bildschirmrand greift zuerst macOS zu
  (Mission Control), und das Desktop-Panel liegt hinter allen Fenstern.
- Update-Hinweis: `UpdateChecker` fragt beim Start und alle 6 Stunden die
  GitHub-Releases-API (`releases/latest`) ab und vergleicht das Tag mit der
  Bundle-Version; neue Versionen erscheinen als Zeile im Dropdown und unter
  Allgemein (Laden = DMG-Asset, Überspringen merkt sich die Version). Kein
  Auto-Install.
- Feature-Katalog (`Features.swift`): jedes Feature hat eine Stufe (heute alle
  frei); Einstellungs-Einstiege laufen über `featureGated`, damit eine spätere
  Pro-Variante nur dort ansetzt.

## Screenshots

<p>
  <img src="docs/shot-dropdown.png" alt="Dropdown auf der neuen Trägerfläche: System-Karte mit Wachhalten und Reinigen, Live-Diagramme, Ablage und Kurzbefehle" width="330" align="top">
  &nbsp;&nbsp;
  <img src="docs/shot-settings.png" alt="Einstellungen — Anzeige mit Hintergrund-Reglern, Kachel-Reihenfolge und Fangstreifen" width="330" align="top">
</p>
<p>
  <img src="docs/shot-tools.png" alt="Einstellungen — Werkzeuge: Wachhalten, Bildschirm reinigen, Kurzbefehl-Auswahl" width="380" align="top">
  &nbsp;&nbsp;
  <img src="docs/shot-fans.png" alt="Einstellungen — Lüfterkurve mit Stützpunkten und Live-Marker" width="380" align="top">
</p>
<p>
  <img src="docs/shot-grid.png" alt="Dropdown im Raster-Layout (2×2)" width="620">
</p>
<p>
  <img src="docs/shot-panel.png" alt="Desktop-Panel auf dem Schreibtisch" width="330" align="top">
  &nbsp;&nbsp;
  <img src="docs/shot-panel-settings.png" alt="Einstellungen — Panel" width="380" align="top">
</p>
<p>
  <img src="docs/shot-split.png" alt="Dropdown im geteilten Layout: Intern und Extern nebeneinander, darunter Ablage und Kurzbefehle" width="330" align="top">
  &nbsp;&nbsp;
  <img src="docs/shot-shelf.png" alt="Ablage: geparkte Dateien mit QuickLook-Vorschau" width="380" align="top">
</p>
<p>
  <img src="docs/shot-catcher.png" alt="Fangstreifen: erscheint beim Ziehen am Bildschirmrand" width="210">
</p>

## Bauen

```bash
./bundle-app.sh
```

Tests: `swift test` (Lüfter-Sicherheitsnetz, Kurve, Hitzeschutz, Versionsvergleich).

Ergebnis: `build/floosh.app` (Release, ad-hoc-signiert, `LSUIElement`).
Installieren: nach `/Applications` kopieren — oder gleich den Installer bauen:

```bash
./Tools/make-dmg.sh
```

Ergebnis: `build/floosh-<version>.dmg` (App + Applications-Verknüpfung).
Die Versionsnummer kommt aus `VERSION`, die Build-Nummer ist die Commit-Anzahl.

## Release

```bash
./Tools/release.sh
```

Baut das DMG, setzt den Tag `v<version>`, pusht und legt das GitHub-Release
mit dem DMG als Asset an (Notizen aus `docs/releases/<version>.md`, sonst
generiert; `--notes "…"` bzw. `--dry-run` möglich). Der Update-Check der App
erkennt genau diese Releases.

Ohne Mac geht dasselbe über GitHub Actions (`.github/workflows/release.yml`):
unter Actions → Release → „Run workflow" starten. Der Workflow baut auf einem
macOS-Runner und veröffentlicht die Version aus `VERSION`. Alternativ startet
ihn ein gepushter Tag `v<version>`.

Signieren mit Developer ID und Beglaubigung durch Apple schalten sich ein,
sobald diese Repository-Secrets hinterlegt sind: `DEVELOPER_ID_P12` (Zertifikat
„Developer ID Application" als .p12, base64), `DEVELOPER_ID_P12_PASSWORD`,
`NOTARY_APPLE_ID`, `NOTARY_PASSWORD` (App-spezifisches Passwort) und
`NOTARY_TEAM_ID`. Ohne Secrets wird wie bisher ad hoc signiert. Lokal geht
dasselbe mit `SIGN_IDENTITY="Developer ID Application: …" ./Tools/release.sh`.
Signiert wird über das Team Kortschak Schriften GmbH (`NWU5B7Y3T3`). Der
Lüfter-Helfer nimmt dann nur noch floosh vom selben Team an
(`CallerRequirement.swift`), ad hoc signierte Builds prüfen nur die Bundle-ID.

Mindestsystem: macOS 14 (Sonoma), Universal Binary (Apple Silicon + Intel).
Liquid Glass gibt es ab macOS 26 — davor rendert dieselbe App eine
Material-Optik (`GlassCompat.swift`). Kein Sandbox-Entitlement nötig.

## Hinweise

- „Netzwerk" misst Interface-Durchsatz (`en*`) — deckt auch Netzlaufwerk-Traffic ab.
  SMB/NFS-Volumes haben keine per-Volume-Zähler ohne Root.
- Interfaces ohne jeglichen bisherigen Traffic (XHC*, tote en*) werden ausgeblendet;
  VPN/virtuelle Interfaces (utun*, awdl* …) optional zuschaltbar.
- SMC-Structs müssen dem 80-Byte-C-Layout des Kernels entsprechen — inklusive
  der 3 Pad-Bytes hinter `SMCKeyInfoData` (sonst sind alle Keys „nicht lesbar").
- Lüfterlose Macs (MacBook Air): `FNum` = 0, die Lüfter-Sektion wird ausgeblendet.
- Die Marken-Logos werden mit fester „Logo-Tinte" gefüllt (weiches Weiß bzw.
  Anthrazit je nach Erscheinungsbild) — `.primary` wird auf Liquid Glass durch
  Vibrancy so stark abgedunkelt, dass die Logos kaum sichtbar waren.
- Disk-Images (`Virtual Interface`) zählen optional zu „Intern" (Standard: aus,
  vermeidet Doppelzählung).
- Synthetische AppleScript-Klicks öffnen MenuBarExtra-Fenster unter macOS 26 nicht —
  für UI-Tests echte CGEvent-HID-Klicks verwenden. Alternativ die Dev-Hooks:
  `floosh --snapshot <ordner>` rendert Dropdown + Label-Varianten offscreen als
  PNG (ohne Glas), `floosh --shoot` zeigt Dropdown/Einstellungen in echten
  Fenstern (echtes Liquid Glass) und meldet Region/Fenster-ID auf stdout für
  ein externes `screencapture` — so entstanden die README-Screenshots
  (`--shoot settings` nur das Einstellungsfenster, `--shoot panel` das
  Desktop-Panel, `--shoot menu` das echte Menüleisten-Fenster,
  `--shoot catcher` den Fangstreifen,
  `--open-settings` das Einstellungsfenster über denselben Weg wie das
  Zahnrad). Für den Lüfter-Helfer gibt es eigene Hooks: `--helper-status`
  zeigt den Zustand, `--helper-ping` prüft per XPC, ob der Helfer wirklich
  antwortet, `--repair-helper` meldet ihn ab und neu an.
  **`--shoot` bildet das Menüleisten-Fenster nicht nach** — es setzt
  seine Größe selbst; Änderungen am Dropdown-Aufbau nur mit `--shoot menu`
  prüfen. Zusätzlich `--demo-shelf`: ersetzt für die Aufnahme den Inhalt der
  Ablage durch Dateien aus dem Projekt, damit keine Arbeitsdateien in den
  README-Bildern landen. Was die Bilder sonst zeigen (Anordnung, sichtbare
  Karten, Kurzbefehl-Auswahl), steht in den UserDefaults — vor einem
  Bilderlauf `defaults export digital.jrn.floosh …` sichern. Vorsicht beim
  Zurückspielen: `defaults import` **ersetzt die Domain nicht, es mergt** —
  testweise gesetzte Schlüssel bleiben stehen und müssen einzeln gelöscht
  werden.
- App-Icon wird per `Tools/make-icon.sh` aus den Marken-Pfaden in
  `BrandLogos.swift` generiert (Navy-Kachel + Doppel-Blitz) und liegt als
  `AppIcon.icns` im Repo.
- `BrandLogos.swift` wurde aus den SVGs konvertiert (SVG-Pfaddaten →
  SwiftUI-`Path`); bei Logo-Änderungen die SVGs austauschen und neu
  konvertieren, nicht die Pfade von Hand editieren.

## Icons von Dritten

Einige Kachel-Icons stammen aus „Core Solid – Free" von [Streamline](https://streamlinehq.com), lizenziert unter [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Die SVG-Quellen liegen in `Logo & Icon Source/streamline-core-solid-free/`. Sie sind mit `Tools/svg2swift.py` (jetzt auch mit SVG-Bögen) in Swift-Pfade umgewandelt (`StreamlineIcons.swift`).

## Lizenz

[MIT](LICENSE) — © 2026 JRN.digital. Ausgenommen sind die Marken: das
floosh-Logo/Doppel-Blitz, die floosh-Wortmarke und die JRN.digital-Wortmarke
(`Logo & Icon Source/`, `jrn Logo Source/`, `BrandLogos.swift`, `AppIcon.icns`)
dürfen nicht für eigene Produkte oder Forks als Kennzeichen verwendet werden.
