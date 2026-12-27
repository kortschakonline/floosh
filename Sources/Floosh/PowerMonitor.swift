import AppKit
import IOKit.ps
import Observation

/// Verlauf, Verbraucher und Zubehör für die Akku-Kachel. Eigenes Objekt neben
/// der `StatsEngine`, weil sich hier nur alle paar Sekunden bis Minuten etwas
/// ändert und die Kachel nicht bei jeder Messrunde neu zeichnen soll.
@MainActor
@Observable
final class PowerMonitor {

    static let shared = PowerMonitor()

    private(set) var history = BatteryHistory()
    private(set) var consumers: [AppPower] = []
    private(set) var accessories: [AccessoryBattery] = []

    /// Verlauf, Verbraucher und Zubehör unter dem Ladestand zeigen
    var showsDetails: Bool {
        didSet { defaults.set(showsDetails, forKey: "power.details") }
    }

    private let defaults = UserDefaults.standard
    private let energy = EnergySampler()
    private var nextEnergy: TimeInterval = 0
    private var nextAccessories: TimeInterval = 0
    private var unsaved = 0
    private var icons: [String: NSImage] = [:]
    private static let isDemo = CommandLine.arguments.contains("--demo-battery")

    init() {
        showsDetails = defaults.object(forKey: "power.details") as? Bool ?? true
        if Self.isDemo {
            loadDemo()
        } else if let data = defaults.data(forKey: "power.history"),
                  var saved = try? JSONDecoder().decode(BatteryHistory.self, from: data) {
            saved.prune(now: Date())
            history = saved
        }
    }

    /// Aus jeder Messrunde der `StatsEngine`; taktet sich selbst herunter.
    func tick(battery: BatterySampler.Reading?) {
        guard !Self.isDemo else { return }
        let now = ProcessInfo.processInfo.systemUptime

        if now >= nextAccessories {
            nextAccessories = now + 30
            let current = AccessorySampler.sample()
            if current != accessories { accessories = current }
        }
        guard let battery else { return }

        if history.record(percent: battery.percent, pluggedIn: battery.isPluggedIn, at: Date()) {
            unsaved += 1
            if unsaved >= 5 { save() }
        }
        if showsDetails, now >= nextEnergy {
            nextEnergy = now + 10
            let current = energy.sample(now: now)
            if current != consumers { consumers = current }
        }
    }

    func save() {
        guard !Self.isDemo, unsaved > 0, let data = try? JSONEncoder().encode(history) else { return }
        defaults.set(data, forKey: "power.history")
        unsaved = 0
    }

    func icon(for app: AppPower) -> NSImage {
        if let icon = icons[app.id] { return icon }
        let icon = NSWorkspace.shared.icon(forFile: app.id)
        icons[app.id] = icon
        return icon
    }

    // MARK: Dev-Hook `--demo-battery`

    /// Erfundener Tag für Bilder: nachts am Netzteil, vormittags unterwegs,
    /// mittags zugeklappt, danach wie der gewählte Demo-Zustand.
    private func loadDemo() {
        let now = Date()
        let onBattery = CommandLine.arguments.contains("battery")
        var level = 62.0
        for minute in stride(from: -24 * 60, through: 0, by: 2) {
            let plugged: Bool
            switch minute {
            case ..<(-900): plugged = true; level = min(80, level + 0.35)
            case ..<(-420): plugged = false; level -= 0.26
            case ..<(-330): continue
            case ..<(-200): plugged = true; level = min(100, level + 1.1)
            default:
                plugged = !onBattery && minute > -40
                level += plugged ? 0.35 : (onBattery ? -0.42 : -0.53)
            }
            history.record(percent: Int(level.rounded()), pluggedIn: plugged,
                           at: now.addingTimeInterval(Double(minute) * 60))
        }
        consumers = [AppPower(id: "/Applications/Safari.app", watts: 3.4),
                     AppPower(id: "/System/Applications/Mail.app", watts: 1.2),
                     AppPower(id: "/System/Applications/Music.app", watts: 0.4)]
        accessories = [["Keychron K0 Max", "Keyboard", 18], ["MX Master 4", "Mouse", 90]].compactMap {
            AccessoryBattery([kIOPSNameKey: $0[0], "Accessory Category": $0[1], kIOPSCurrentCapacityKey: $0[2]])
        }
    }
}

extension StatsEngine {
    /// Die Akku-Kachel gibt es mit eigenem Akku oder mit Akku-Zubehör.
    var hasPowerCard: Bool { battery != nil || !PowerMonitor.shared.accessories.isEmpty }
}
