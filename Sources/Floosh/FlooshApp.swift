import AppKit

/// Start ohne SwiftUI-`App`: Die verlangt mindestens eine Szene, und die
/// früher dafür eingetragene `Settings`-Szene öffnete macOS bei jedem Start von
/// selbst, 440 pt breit und so hoch wie der ganze Anzeige-Tab. Alle Fenster
/// legt floosh selbst an (siehe `SettingsWindowController`).
@main
@MainActor
enum FlooshApp {
    /// `NSApplication.delegate` ist schwach, also hier festhalten.
    private static let appDelegate = AppDelegate()

    static func main() {
        let app = NSApplication.shared
        // `floosh --diagnostics`: Diagnose-Bericht ausgeben und beenden
        // (auch per ssh abrufbar, ohne die laufende App zu stören)
        if CommandLine.arguments.contains("--diagnostics") {
            print(Diagnostics.report())
            exit(0)
        }
        HelperRepair.runIfRequested()
        // Vor allem anderen: Ist floosh zuletzt mehrmals früh abgestürzt,
        // Panel, Island und Organizer für diesen Start abschalten
        if !DebugSnapshot.isActive, !DebugSnapshot.shootRequested {
            SafeStart.evaluate()
        }
        let engine = StatsEngine.shared
        DebugSnapshot.runIfRequested(engine: engine)
        if !DebugSnapshot.isActive {
            UpdateChecker.shared.startLoop()
        }
        if !DebugSnapshot.isActive, !DebugSnapshot.shootRequested {
            // Fenster erst anlegen, wenn AppKit den Start abgeschlossen hat
            Task { @MainActor in DesktopPanelController.shared.attach(engine: engine) }
        }

        app.delegate = appDelegate
        app.mainMenu = MainMenu.build()
        app.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Reine Menüleisten-App: kein Dock-Icon, auch beim Start über `swift run`
        NSApp.setActivationPolicy(.accessory)
        MainActor.assumeIsolated {
            guard !DebugSnapshot.isActive, !DebugSnapshot.shootRequested else { return }
            MenuBarController.start(engine: .shared)
            // Erzeugt den Wächter; er startet seine Schleife nur, wenn der
            // Fangstreifen oder die Island Datei-Drags sehen wollen.
            _ = DragCatcher.shared
            IslandController.shared.attach(engine: .shared)
            MenuBarOrganizer.shared.start()
            SafeStart.explainIfNeeded()
            StatusItemWatch.start { MenuBarController.shared?.statusItemForDiagnostics }
        }
    }

    @objc func openSettings(_ sender: Any?) {
        MainActor.assumeIsolated { SettingsLauncher.open() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Manuelle Lüftersteuerung nicht verwaist zurücklassen
        MainActor.assumeIsolated {
            SafeStart.markStable()
            PowerMonitor.shared.save()
            FanService.shared.relinquishOnQuit()
            FileShelf.shared.clearOnQuitIfNeeded()
            // Sonst bliebe die Energie-Zusicherung bis zum Abmelden stehen
            KeepAwake.shared.stop()
            CleanScreen.shared.stop()
        }
    }
}

/// `floosh --repair-helper` meldet den Lüfter-Helper ab und neu an und
/// beendet sich dann. Gedacht für den Fall, dass die Registrierung nach
/// einem Update nicht mehr zur Binary passt und die Oberfläche deshalb gar
/// nicht erst erreichbar ist — und um den Zustand ohne Klicken zu prüfen.
@MainActor
enum HelperRepair {
    static func runIfRequested() {
        let args = CommandLine.arguments
        let wantsPing = args.contains("--helper-ping")
        guard args.contains("--repair-helper") || args.contains("--helper-status") || wantsPing else { return }
        let fans = FanService.shared
        print("Bundle:  \(Bundle.main.bundlePath)")
        print("Build:   \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")")
        print("Zustand: \(fans.helperState)")
        if args.contains("--repair-helper") {
            fans.reregisterHelper()
            // Die Neuregistrierung läuft mit Pausen — hier darauf warten.
            Task { @MainActor in
                while fans.isReregistering { try? await Task.sleep(for: .milliseconds(200)) }
                print("nachher: \(fans.helperState)")
                if let error = fans.lastError { print("Fehler:  \(error)") }
                if wantsPing {
                    fans.pingHelperForDiagnostics { line in print(line); exit(0) }
                } else {
                    exit(0)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
                print("Abbruch: Neuregistrierung dauert zu lange")
                exit(1)
            }
            RunLoop.main.run()
        }
        guard wantsPing else { exit(0) }
        // Echter XPC-Kontakt: Antwortet der Helper, läuft die Steuerung.
        fans.pingHelperForDiagnostics { line in
            print(line)
            exit(0)
        }
        // Antwortet niemand, nicht ewig hängen bleiben
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
            print("Antwort: keine (Zeitüberschreitung)")
            exit(1)
        }
        RunLoop.main.run()
    }
}
