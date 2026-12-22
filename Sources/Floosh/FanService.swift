import Foundation
import ServiceManagement
import Observation
#if canImport(FlooshShared)
import FlooshShared
#endif

/// Steuert den privilegierten Lüfter-Helper (LaunchDaemon) per XPC.
///
/// Ablauf: Der Helper liegt im App-Bundle und wird einmalig über
/// `SMAppService.daemon` registriert — macOS verlangt dafür die Freigabe in
/// Systemeinstellungen → Allgemein → Anmeldeobjekte. Danach kann floosh die
/// Lüfter auf feste Drehzahlen stellen; in den Modi Manuell und Kurve hält
/// ein periodisches Lebenszeichen den Helper wach, sonst kehrt er nach 3 Minuten
/// selbstständig zur Automatik zurück.
///
/// Kurven-Modus: Die App wertet die Lüfterkurve bei jeder Messrunde des
/// StatsEngine aus (`curveTick`) und schickt dem Helper nur dann eine neue
/// Drehzahl, wenn sich der gerundete Zielwert ändert. Der Helper selbst kennt
/// keine Kurve — er bleibt die minimale Root-Komponente.
@MainActor
@Observable
final class FanService {

    static let shared = FanService()

    enum Mode: String {
        case auto, manual, curve
    }

    enum HelperState: Equatable {
        case unavailable(String)   // z. B. nicht registrierbar (nicht in /Applications)
        case needsRegistration
        case needsApproval
        /// Registriert, aber die Registrierung gehört zu einer älteren
        /// Ausgabe der App — der Helper startet nicht (siehe `syncRegistration`).
        case staleRegistration
        case ready
    }

    var mode: Mode = .auto
    /// Manuelle Drehzahl in Prozent (0 = Min-RPM, 100 = Max-RPM).
    var percent: Double
    var favorite1: Double { didSet { defaults.set(favorite1, forKey: "ds.fanFav1") } }
    var favorite2: Double { didSet { defaults.set(favorite2, forKey: "ds.fanFav2") } }
    /// Temperaturkurve; Änderungen wirken im Kurven-Modus sofort.
    var curve: FanCurve {
        didSet {
            if let data = try? JSONEncoder().encode(curve) {
                defaults.set(data, forKey: "ds.fanCurve")
            }
            applyCurve(force: false)
        }
    }
    // MARK: Hitzeschutz

    /// Im Auto-Modus bei Hitze vorübergehend Vollgas geben — für längere
    /// Volllast wie Blender-Rendern am Mac mini: Normal regelt macOS leise,
    /// wird CPU oder GPU zu heiß, übernimmt floosh mit 100 %, bis die
    /// Temperatur deutlich gesunken ist (Hysterese).
    var boostEnabled: Bool {
        didSet {
            defaults.set(boostEnabled, forKey: "ds.fanBoost")
            if !boostEnabled { endBoost() }
        }
    }
    /// Ab dieser Temperatur (°C, wärmster Sensor) Vollgas …
    var boostOn: Double {
        didSet {
            defaults.set(boostOn, forKey: "ds.fanBoostOn")
            if boostOff > boostOn - 5 { boostOff = boostOn - 5 }
        }
    }
    /// … und erst unter dieser Temperatur zurück zur Automatik.
    var boostOff: Double { didSet { defaults.set(boostOff, forKey: "ds.fanBoostOff") } }
    /// Läuft der Lüfter gerade wegen des Hitzeschutzes auf Vollgas?
    var boostActive: Bool { heat.isActive }
    private var heat = HeatGuard()
    /// Temperatur, die der Hitzeschutz gerade sieht (wärmster Sensor).
    private(set) var boostTemp: Double?
    private var lastApprovalCheck = Date.distantPast
    private var curveSensor = SensorWatch()
    private var boostSensor = SensorWatch()

    /// Geglättete Sensortemperatur, die die Kurve gerade sieht.
    private(set) var curveTemp: Double?
    /// Aus der Kurve berechnete Zieldrehzahl in Prozent (auch außerhalb des
    /// Kurven-Modus, als Vorschau).
    private(set) var curveTarget: Double?
    private(set) var helperState: HelperState = .needsRegistration
    private(set) var lastError: String?

    private let defaults = UserDefaults.standard
    private var connection: NSXPCConnection?
    /// Fortlaufende Nummer der Verbindung: Meldungen einer abgelösten
    /// Verbindung dürfen die neue nicht treffen, und mehrere Fehler
    /// derselben Verbindung zählen nur einmal.
    private var connectionID = 0
    private var lastFailedConnectionID = 0
    private var link = HelperLink()
    private var heartbeat: Task<Void, Never>?
    private var recovery: Task<Void, Never>?
    private var lastSentPercent: Double?
    private var lastCurveTick: Date?
    private var service: SMAppService { SMAppService.daemon(plistName: fanHelperPlistName) }

    init() {
        percent = defaults.object(forKey: "ds.fanPercent") as? Double ?? 50
        favorite1 = defaults.object(forKey: "ds.fanFav1") as? Double ?? 40
        favorite2 = defaults.object(forKey: "ds.fanFav2") as? Double ?? 80
        boostEnabled = defaults.object(forKey: "ds.fanBoost") as? Bool ?? false
        boostOn = defaults.object(forKey: "ds.fanBoostOn") as? Double ?? 90
        boostOff = defaults.object(forKey: "ds.fanBoostOff") as? Double ?? 75
        curve = defaults.data(forKey: "ds.fanCurve")
            .flatMap { try? JSONDecoder().decode(FanCurve.self, from: $0) } ?? .standard
        // Nur der Kurven-Modus überlebt einen Neustart — eine feste manuelle
        // Drehzahl soll nicht unbemerkt weiterlaufen.
        if defaults.string(forKey: "ds.fanMode") == Mode.curve.rawValue {
            mode = .curve
        }
        refreshHelperState()
        verifyHelperReachable()
    }

    /// Prüft beim Start, ob der registrierte Helper wirklich antwortet.
    ///
    /// Nötig, weil `service.status` lügt: `SMAppService.register()` hinterlegt
    /// beim Daemon eine Startbedingung auf den *cdhash* der Helper-Binary.
    /// Passt die nicht mehr — etwa weil die Registrierung von einer viel
    /// älteren Ausgabe stammt —, lehnt launchd den Start mit `EX_CONFIG` ab,
    /// während der Status weiterhin `.enabled` meldet. Erst der XPC-Kontakt
    /// bringt es an den Tag; nach zwei Fehlern in Folge setzt
    /// `connectionFailed` dann `staleRegistration`.
    ///
    /// Bewusst kein Vergleich von Build-Nummern: Der cdhash der Helper-Binary
    /// ändert sich nicht bei jedem Release, ein Update allein ist also kein
    /// Grund, dem Benutzer eine Neuregistrierung samt Freigabe zuzumuten.
    private func verifyHelperReachable() {
        guard case .ready = helperState else { return }
        probeHelper()
    }

    /// Harmloser Kontakt: Antwortet der Helper, ist die Verbindung gesund.
    private func probeHelper() {
        proxy()?.version { [weak self] _ in
            Task { @MainActor in self?.linkSucceeded() }
        }
    }

    /// Der Helper hat geantwortet — ggf. aus dem Fehlerzustand zurückkehren
    /// und die gewünschte Drehzahl neu setzen.
    private func linkSucceeded() {
        if link.failures > 0 {
            link.succeeded()
            lastError = nil
        }
        recovery?.cancel()
        recovery = nil
        guard helperState == .staleRegistration else { return }
        helperState = .ready
        lastError = nil
        lastSentPercent = nil
        syncFans()
    }

    /// Verbindung gescheitert: merken, dass der letzte Wert nicht mehr gilt,
    /// und von selbst wieder anklopfen.
    private func connectionFailed(id: Int, message: String) {
        guard id > lastFailedConnectionID else { return }
        lastFailedConnectionID = id
        if id == connectionID {
            connection?.invalidate()
            connection = nil
        }
        lastError = "Helper nicht erreichbar: \(message)"
        lastSentPercent = nil
        link.failed(now: Date())
        // Meldet das System den Dienst als aktiv, obwohl wiederholt niemand
        // antwortet, passt fast immer die Registrierung nicht mehr zur Binary.
        if link.isStale, helperState == .ready { helperState = .staleRegistration }
        recovery?.cancel()
        let delay = max(1, link.retryAt.timeIntervalSinceNow)
        recovery = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.probeHelper()
        }
    }

    /// Registrierung erneuern: abmelden, warten, neu anmelden.
    ///
    /// `register()` allein genügt nicht — auf einen bereits registrierten
    /// Dienst wirkt es nicht, die alte Startbedingung bliebe stehen. Und das
    /// Anmelden darf dem Abmelden nicht auf dem Fuß folgen: Solange das
    /// System den alten Eintrag noch abräumt, scheitert es mit „Operation not
    /// permitted" — und dann wäre gar nichts mehr registriert. Deshalb mit
    /// Pause und mehreren Anläufen.
    func reregisterHelper() {
        guard !isReregistering else { return }
        isReregistering = true
        lastError = nil
        Task { @MainActor in
            defer { isReregistering = false }
            // Erst die Lüfter zurückgeben: Das Abmelden beendet den Helper,
            // danach könnte es bis zur Freigabe niemand mehr
            lastSentPercent = nil
            stopHeartbeat()
            proxy()?.setAuto { _ in }
            try? await Task.sleep(for: .milliseconds(500))
            try? await service.unregister()
            var lastFailure: Error?
            for attempt in 0..<3 {
                try? await Task.sleep(for: .milliseconds(attempt == 0 ? 700 : 1800))
                do {
                    try service.register()
                    connection?.invalidate()
                    connection = nil
                    link.succeeded()
                    lastSentPercent = nil
                    refreshHelperState()
                    probeHelper()
                    return
                } catch {
                    lastFailure = error
                }
            }
            refreshHelperState()
            if helperState == .needsApproval {
                SMAppService.openSystemSettingsLoginItems()
            } else if let lastFailure {
                helperState = .unavailable("Neuregistrierung fehlgeschlagen: \(lastFailure.localizedDescription)")
            }
        }
    }

    /// Läuft gerade eine Neuregistrierung? (Doppelklicks abfangen.)
    private(set) var isReregistering = false

    // MARK: Helper-Registrierung

    func refreshHelperState() {
        switch service.status {
        // „Aktiv" laut System genügt nicht, solange niemand antwortet
        case .enabled: helperState = link.isStale ? .staleRegistration : .ready
        case .requiresApproval: helperState = .needsApproval
        case .notRegistered, .notFound: helperState = .needsRegistration
        @unknown default: helperState = .needsRegistration
        }
    }

    /// Registriert den Daemon; führt je nach Systemzustand zur Freigabe-Abfrage.
    func registerHelper() {
        lastError = nil
        do {
            try service.register()
            refreshHelperState()
        } catch {
            refreshHelperState()
            if helperState == .needsApproval {
                SMAppService.openSystemSettingsLoginItems()
            } else {
                let hint = Bundle.main.bundlePath.hasPrefix("/Applications")
                    ? ""
                    : " — floosh muss dafür in /Applications liegen"
                helperState = .unavailable("Registrierung fehlgeschlagen: \(error.localizedDescription)\(hint)")
            }
        }
    }

    func openApprovalSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    // MARK: XPC

    private func proxy() -> FlooshFanHelperProtocol? {
        if connection == nil {
            connectionID += 1
            let id = connectionID
            let c = NSXPCConnection(machServiceName: fanHelperMachName, options: .privileged)
            c.remoteObjectInterface = NSXPCInterface(with: FlooshFanHelperProtocol.self)
            // XPC ruft beide Handler auf eigenen Threads auf — `@Sendable`,
            // damit Swift sie nicht für Hauptthread-Code hält
            c.invalidationHandler = { @Sendable [weak self] in
                Task { @MainActor in
                    guard let self, self.connectionID == id else { return }
                    self.connection = nil
                }
            }
            c.resume()
            connection = c
        }
        let id = connectionID
        return connection?.remoteObjectProxyWithErrorHandler { @Sendable [weak self] error in
            let message = error.localizedDescription
            Task { @MainActor in self?.connectionFailed(id: id, message: message) }
        } as? FlooshFanHelperProtocol
    }

    /// Nur für `--helper-ping`: fragt die Protokoll-Version des laufenden
    /// Helpers ab. Kommt eine Antwort, steht die privilegierte Verbindung.
    func pingHelperForDiagnostics(_ done: @escaping @Sendable (String) -> Void) {
        guard let proxy = proxy() else {
            done("Antwort: keine Verbindung möglich")
            return
        }
        proxy.version { version in
            done("Antwort: Helper läuft, Protokoll-Version \(version) (erwartet \(fanHelperVersion))")
        }
    }

    // MARK: Steuerung

    func setAuto() {
        heat.reset()
        mode = .auto
        persistMode()
        lastError = nil
        handBack()
    }

    func setManual(percent newPercent: Double? = nil) {
        if let newPercent { percent = min(max(newPercent, 0), 100) }
        defaults.set(percent, forKey: "ds.fanPercent")
        heat.reset()
        mode = .manual
        persistMode()
        lastError = nil
        syncFans(force: true)
    }

    func setCurve() {
        heat.reset()
        mode = .curve
        persistMode()
        lastError = nil
        applyCurve(force: true)
    }

    /// Wird vom StatsEngine nach jeder Abtastung mit den aktuellen
    /// Die-Temperaturen aufgerufen.
    func curveTick(cpuTemp: Double?, gpuTemp: Double?) {
        let now = Date()
        defer { lastCurveTick = now }
        checkApproval(now: now)
        boostTick(hottest: [cpuTemp, gpuTemp].compactMap { $0 }.max(), now: now)

        let raw = curve.temperature(cpu: cpuTemp, gpu: gpuTemp)
        let lost = curveSensor.isLost(hasValue: raw != nil, now: now)
        guard let raw else {
            // Kurze Aussetzer überbrücken; bleibt der Sensor weg, die Lüfter
            // an macOS zurückgeben statt blind die letzte Drehzahl zu halten
            if lost {
                curveTemp = nil
                curveTarget = nil
                if mode == .curve, lastSentPercent != nil { handBack() }
            }
            syncFans()
            return
        }
        // Asymmetrische Glättung: schnell hochregeln, langsam zurück —
        // kein Flattern bei kurzen Lastspitzen, kein Nachlaufen beim Aufheizen.
        if let prev = curveTemp, let last = lastCurveTick {
            let dt = max(0, now.timeIntervalSince(last))
            let tau: Double = raw > prev ? 3 : 20
            curveTemp = prev + (1 - exp(-dt / tau)) * (raw - prev)
        } else {
            curveTemp = raw
        }
        applyCurve(force: false)
    }

    /// Die Freigabe erteilt man in den Systemeinstellungen, floosh erfährt
    /// davon nichts. Solange die Steuerung gebraucht wird, deshalb selbst
    /// nachsehen statt zu warten, bis jemand das Dropdown öffnet.
    private func checkApproval(now: Date) {
        guard mode != .auto || boostEnabled, !isReregistering,
              helperState == .needsApproval || helperState == .needsRegistration,
              now.timeIntervalSince(lastApprovalCheck) >= 10 else { return }
        lastApprovalCheck = now
        guard service.status == .enabled else { return }
        refreshHelperState()
        probeHelper()
    }

    /// Hitzeschutz: nur im Auto-Modus. Über der Schwelle (länger als
    /// `HeatGuard.delay`) Vollgas, unter der unteren Schwelle zurück zu macOS.
    private func boostTick(hottest: Double?, now: Date) {
        boostTemp = hottest
        let lost = boostSensor.isLost(hasValue: hottest != nil, now: now)
        guard boostEnabled, mode == .auto else { return }
        guard let temp = hottest else {
            if lost { endBoost() }
            return
        }
        var next = heat
        next.update(temp: temp, on: boostOn, off: boostOff,
                    canStart: helperState == .ready, now: now)
        guard next != heat else { return }
        let wasActive = heat.isActive
        heat = next
        if wasActive, !next.isActive { handBack() }
    }

    /// Hitzeschutz beenden und die Regelung an macOS zurückgeben.
    private func endBoost() {
        let wasActive = boostActive
        heat.reset()
        if wasActive, mode == .auto { handBack() }
    }

    /// Zielwert aus der Kurve neu berechnen und an den Helper geben, falls
    /// er sich geändert hat.
    private func applyCurve(force: Bool) {
        curveTarget = curveTemp.map { curve.percent(at: $0).rounded() }
        syncFans(force: force)
    }

    /// Was die Lüfter gerade tun sollen; `nil` = macOS regelt.
    private var desiredPercent: Double? {
        switch mode {
        case .manual: percent
        case .curve: curveTarget
        case .auto: boostActive ? 100 : nil
        }
    }

    /// Der eine Weg, auf dem Drehzahlen zum Helper gehen. Im Manuell-Modus
    /// wird nur nach einem Fehler oder ausdrücklich gesendet — sonst liefe
    /// der Regler schon während des Ziehens mit.
    private func syncFans(force: Bool = false) {
        guard let value = desiredPercent, helperState == .ready, !isReregistering else { return }
        guard force || (link.mayRetry(now: Date())
                        && (lastSentPercent == nil || (mode != .manual && value != lastSentPercent)))
        else { return }
        send(value)
    }

    private func send(_ value: Double) {
        // Optimistisch merken, damit dicht folgende Ticks nicht doppelt senden;
        // bei Fehler zurücksetzen, damit ein späterer Tick es erneut versucht.
        lastSentPercent = value
        startHeartbeat()
        proxy()?.setManual(percent: value) { [weak self] error in
            Task { @MainActor in
                guard let self else { return }
                self.lastError = error
                if error == nil {
                    self.linkSucceeded()
                } else {
                    self.lastSentPercent = nil
                    self.link.rejected(now: Date())
                }
            }
        }
    }

    /// Lüfter an macOS zurückgeben. Klappt das nicht, bleibt das Lebenszeichen
    /// aus und der Helper tut es nach drei Minuten selbst.
    private func handBack() {
        lastSentPercent = nil
        stopHeartbeat()
        guard helperState == .ready else { return }
        proxy()?.setAuto { [weak self] error in
            Task { @MainActor in self?.lastError = error }
        }
    }

    private func persistMode() {
        defaults.set(mode == .curve ? Mode.curve.rawValue : Mode.auto.rawValue, forKey: "ds.fanMode")
    }

    /// Beim Beenden der App die Regelung zurückgeben (Best Effort; falls die
    /// App abstürzt, greift die Frist des Helpers).
    func relinquishOnQuit() {
        guard mode != .auto || boostActive, helperState == .ready else { return }
        proxy()?.setAuto { _ in }
        // Dem XPC-Call einen Moment Zeit geben, bevor der Prozess endet.
        Thread.sleep(forTimeInterval: 0.15)
    }

    /// Lebenszeichen alle 30 s: die gültige Drehzahl erneut senden statt nur
    /// zu pingen. Ist der Helper neu gestartet oder hat das System die Lüfter
    /// (etwa im Ruhezustand) zurückgenommen, stimmt es danach wieder. Ohne
    /// gültigen Wert kein Lebenszeichen — dann soll die Frist des Helpers
    /// ablaufen.
    private func startHeartbeat() {
        guard heartbeat == nil else { return }
        heartbeat = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled, let self else { return }
                if let value = self.lastSentPercent, self.helperState == .ready {
                    self.send(value)
                }
            }
        }
    }

    private func stopHeartbeat() {
        heartbeat?.cancel()
        heartbeat = nil
    }
}
