import SwiftUI
import AppKit

/// README-Screenshots aus echten Fenstern: Dropdown (auf dunklem Backdrop)
/// und Einstellungsfenster, mit echtem Liquid Glass.
///
/// Die App kann eigene Fenster unter macOS 26 nicht mehr selbst abbilden
/// (`CGWindowListCreateImage*` entfernt, ScreenCaptureKit verlangt
/// Bildschirmaufnahme-Rechte). Darum zeigt `--shoot` die Szenen nur an und
/// meldet Region bzw. Fenster-ID auf stdout — ein externes `screencapture`
/// macht die Aufnahmen:
///
///   DROPDOWN <x>,<y>,<w>,<h>   (Region, Ursprung oben links, ~10 s sichtbar)
///   SETTINGS <windowNumber>    (für `screencapture -o -l<id>`, ~10 s sichtbar)
@MainActor
enum RealWindowShots {

    static func run(engine: StatsEngine) async {
        if CommandLine.arguments.contains("--demo-shelf") { fillShelfForScreenshots() }
        // `--shoot settings [display|measurement|fans|panel|general]`: nur das
        // Einstellungsfenster (optional mit Start-Tab), ohne Warmlaufphase;
        // `--shoot panel`: nur das Desktop-Panel (auf Backdrop, nach Warmlauf)
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--shoot"), args.count > idx + 1 {
            switch args[idx + 1] {
            case "settings":
                let tab = args.count > idx + 2 ? SettingsTab(rawValue: args[idx + 2]) : nil
                await presentSettings(engine: engine, tab: tab ?? .display)
                return
            case "menu":
                // Das echte Menüleisten-Fenster (eigener NSStatusItem) —
                // nur so lässt sich seine Größe überhaupt prüfen.
                engine.chartWindow = 30
                try? await Task.sleep(for: .seconds(4))
                let controller = MenuBarController(engine: engine)
                controller.open()
                try? await Task.sleep(for: .seconds(1))
                if let frame = controller.panelFrame {
                    announceRegion("MENU", frame: frame)
                } else {
                    print("MENU-FEHLER: kein Fenster")
                    flushStdout()
                }
                try? await Task.sleep(for: .seconds(10))
                controller.close()
                return
            case "island":
                // `--shoot island [idle|peek|expanded|alert] [live|shelf|music|battery|tools]`
                IslandController.shared.attach(engine: engine)
                IslandController.shared.holdOpen = true
                try? await Task.sleep(for: .seconds(3))
                let mode = args.count > idx + 2 ? args[idx + 2] : "expanded"
                if args.count > idx + 3, let tab = IslandTab(rawValue: args[idx + 3]) {
                    IslandController.shared.model.tab = tab
                }
                switch mode {
                case "idle": IslandController.shared.setMode(.idle)
                case "peek": IslandController.shared.setMode(.peek)
                case "alert":
                    IslandController.shared.show(IslandAlert(symbol: "bolt.fill", color: .green,
                                                             text: "Netzteil angeschlossen · 100 W"))
                default: IslandController.shared.setMode(.expanded)
                }
                try? await Task.sleep(for: .seconds(1))
                if let frame = IslandController.shared.panelFrame {
                    announceRegion("ISLAND", frame: frame)
                }
                try? await Task.sleep(for: .seconds(8))
                return
            case "catcher":
                // Der Fangstreifen lässt sich nicht „von selbst" auslösen —
                // hier wird er direkt gezeigt, um ihn ansehen zu können.
                try? await Task.sleep(for: .seconds(2))
                DragCatcherWindow.shared.show(edge: .right)
                try? await Task.sleep(for: .seconds(1))
                if let frame = DragCatcherWindow.shared.frame {
                    announceRegion("CATCHER", frame: frame)
                } else {
                    print("CATCHER-FEHLER: kein Fenster")
                    flushStdout()
                }
                try? await Task.sleep(for: .seconds(10))
                DragCatcherWindow.shared.hide()
                return
            case "panel":
                engine.chartWindow = 30
                try? await Task.sleep(for: .seconds(34))
                await presentOnBackdrop("PANEL", width: nil) {
                    DesktopPanelView(engine: engine)
                }
                return
            default:
                break
            }
        }

        // Kompaktes Diagramm-Fenster, damit die Verlaufslinien nach der
        // Warmlaufphase die volle Breite füllen
        engine.chartWindow = 30
        engine.showPeaks = true
        engine.showDevices = true
        try? await Task.sleep(for: .seconds(34))

        await presentDropdown(engine: engine)
        await presentSettings(engine: engine)
    }

    /// Für die README-Bilder: die Ablage mit Dateien aus dem Projekt füllen
    /// statt mit dem, was gerade zufällig darin liegt. Der Aufruf ersetzt den
    /// gespeicherten Inhalt — nur für `--demo-shelf` gedacht.
    private static func fillShelfForScreenshots() {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let candidates = [
            "docs/shot-panel.png", "docs/shot-grid.png", "README.md",
            "docs", "Tools/release.sh",
        ].map { root.appendingPathComponent($0) }
        let existing = candidates.filter { FileManager.default.fileExists(atPath: $0.path) }
        FileShelf.shared.clear()
        FileShelf.shared.add(existing)
        FileShelf.shared.showInDropdown = true
    }

    // MARK: Dropdown

    private static func presentDropdown(engine: StatsEngine) async {
        // Keine künstliche Rückwand mehr: Seit 1.7 bringt das Dropdown seine
        // eigene Trägerfläche mit (Einstellung „Fläche").
        await presentOnBackdrop("DROPDOWN", width: engine.dropdownWidth) {
            DropdownView(engine: engine)
        }
    }

    /// Zeigt eine View in einem rahmenlosen Fenster auf dunklem Backdrop und
    /// meldet die Region unter `label`.
    private static func presentOnBackdrop<Content: View>(_ label: String, width: CGFloat?,
                                                         @ViewBuilder content: () -> Content) async {
        let panel = makeWindow(size: NSSize(width: width ?? 1, height: 1))
        panel.contentView = NSHostingView(rootView:
            content().environment(\.colorScheme, .dark)
        )
        panel.setContentSize(panel.contentView!.fittingSize)

        // Backdrop: dunkle Fläche hinter dem Panel, durch die das Glas schimmert
        let margin: CGFloat = 30
        let backdrop = makeWindow(size: NSSize(width: panel.frame.width + 2 * margin,
                                               height: panel.frame.height + 2 * margin))
        backdrop.contentView = NSHostingView(rootView:
            LinearGradient(colors: [Color(red: 0.10, green: 0.11, blue: 0.16),
                                    Color(red: 0.05, green: 0.05, blue: 0.09)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
        )

        center(backdrop)
        panel.setFrameOrigin(NSPoint(x: backdrop.frame.minX + margin,
                                     y: backdrop.frame.minY + margin))
        backdrop.orderFront(nil)
        panel.orderFront(nil)

        announceRegion(label, frame: backdrop.frame)
        try? await Task.sleep(for: .seconds(10))
        panel.orderOut(nil)
        backdrop.orderOut(nil)
    }

    // MARK: Einstellungen

    private static func presentSettings(engine: StatsEngine, tab: SettingsTab = .display) async {
        let window = NSWindow(contentRect: .zero,
                              styleMask: [.titled, .closable],
                              backing: .buffered, defer: false)
        window.title = "floosh"
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        window.level = .statusBar
        // Wie das echte Settings-Fenster: Tab-Leiste zentriert statt Overflow
        window.toolbarStyle = .preference
        // Etwas breiter als die 440-pt-Form, sonst rutscht die Tab-Leiste
        // unter die Fensterknöpfe (NSHostingView zieht das Fenster sonst
        // wieder auf die Idealbreite zusammen)
        window.contentView = NSHostingView(rootView:
            SettingsWindow(engine: engine, initialTab: tab).frame(width: 620))
        window.setContentSize(window.contentView!.fittingSize)
        center(window)
        window.orderFront(nil)

        print("SETTINGS \(window.windowNumber)")
        flushStdout()
        try? await Task.sleep(for: .seconds(10))
        window.orderOut(nil)
    }

    // MARK: Helfer

    private static func makeWindow(size: NSSize) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.borderless], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.appearance = NSAppearance(named: .darkAqua)
        w.isReleasedWhenClosed = false
        w.level = .statusBar
        return w
    }

    /// Auf dem Primärbildschirm zentrieren — derselbe, auf den sich
    /// `announceRegion` bezieht (bei mehreren Displays sonst falsche Region).
    private static func center(_ window: NSWindow) {
        guard let screen = NSScreen.screens.first else { return }
        let f = window.frame
        window.setFrameOrigin(NSPoint(x: (screen.frame.midX - f.width / 2).rounded(),
                                      y: (screen.frame.midY - f.height / 2).rounded()))
    }

    /// Meldet eine Fenster-Region in `screencapture -R`-Koordinaten
    /// (Punkte, Ursprung oben links des Hauptbildschirms).
    private static func announceRegion(_ label: String, frame: NSRect) {
        guard let screen = NSScreen.screens.first else { return }
        let topLeftY = screen.frame.maxY - frame.maxY
        print("\(label) \(Int(frame.minX)),\(Int(topLeftY)),\(Int(frame.width)),\(Int(frame.height))")
        flushStdout()
    }

    private static func flushStdout() {
        fflush(stdout)
    }
}
