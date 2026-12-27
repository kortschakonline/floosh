import AppKit

/// Hauptmenü der App. Als reine Menüleisten-App zeigt floosh es nie an, aber
/// die Tastenkürzel hängen daran: ohne Menü gäbe es in den Einstellungen kein
/// ⌘C/⌘V, kein ⌘W und kein ⌘Q.
@MainActor
enum MainMenu {

    static func build() -> NSMenu {
        let main = NSMenu()

        let app = add("floosh", to: main)
        let settings = app.addItem(withTitle: "Einstellungen …",
                                   action: #selector(AppDelegate.openSettings(_:)), keyEquivalent: ",")
        settings.target = NSApp.delegate
        app.addItem(.separator())
        app.addItem(withTitle: "floosh ausblenden", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "floosh beenden", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let edit = add("Bearbeiten", to: main)
        edit.addItem(withTitle: "Widerrufen", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Wiederholen", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Ausschneiden", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Kopieren", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Einsetzen", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Alles auswählen", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let window = add("Fenster", to: main)
        window.addItem(withTitle: "Schließen", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        return main
    }

    private static func add(_ title: String, to main: NSMenu) -> NSMenu {
        let menu = NSMenu(title: title)
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        main.addItem(item)
        return menu
    }
}
