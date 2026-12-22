import Foundation

/// Was der Helper mit den Lüftern tun kann — in der App-Welt das SMC, in den
/// Tests eine Attrappe.
public protocol FanHardware {
    var fanCount: Int { get }
    func setManual(fan: Int, percent: Double) throws
    func setAuto(fan: Int) throws
}

/// Merkt sich über einen Neustart des Helpers hinweg, dass floosh die Lüfter
/// übernommen hat.
public protocol FanOwnershipStore {
    var isOwned: Bool { get nonmutating set }
}

/// Merkdatei in `/var/run`: nur für Root beschreibbar und nach einem
/// Neustart des Macs leer — genau wie der Manuell-Modus im SMC.
public struct FileOwnershipStore: FanOwnershipStore {
    private let path: String

    public init(path: String = "/var/run/digital.jrn.floosh.fanhelper.manual") {
        self.path = path
    }

    public var isOwned: Bool {
        get { FileManager.default.fileExists(atPath: path) }
        nonmutating set {
            if newValue {
                FileManager.default.createFile(atPath: path, contents: Data())
            } else {
                try? FileManager.default.removeItem(atPath: path)
            }
        }
    }
}

/// Die Entscheidungen des Lüfter-Helpers, ohne XPC und SMC — damit das
/// Sicherheitsnetz prüfbar ist.
///
/// Grundsatz: Sobald ein Lüfter manuell laufen *könnte*, gilt der
/// Manuell-Modus als aktiv. Er endet erst, wenn alle Lüfter nachweislich
/// zurück an macOS gegeben sind.
public final class FanControlCore {
    private let hardware: FanHardware
    private let store: FanOwnershipStore
    private let timeout: TimeInterval
    private var lastContact: TimeInterval

    public private(set) var manualActive: Bool

    /// Zeiten sind Sekunden Systemlaufzeit (`systemUptime`): Sie stehen im
    /// Ruhezustand still, das Aufwachen löst also keinen Fehlalarm aus.
    public init(hardware: FanHardware, store: FanOwnershipStore,
                timeout: TimeInterval = 180, now: TimeInterval) {
        self.hardware = hardware
        self.store = store
        self.timeout = timeout
        lastContact = now
        // Hat ein Vorgänger die Lüfter übernommen und ist gestorben, läuft
        // die Frist weiter: Meldet sich floosh nicht, geht es auf Automatik
        manualActive = store.isOwned
    }

    public func setManual(percent: Double, now: TimeInterval) -> String? {
        let count = hardware.fanCount
        guard count > 0 else { return "Keine Lüfter vorhanden" }
        guard percent.isFinite else { return "Ungültige Drehzahl" }
        lastContact = now
        // Vor dem ersten Schreiben merken — bricht es mittendrin ab, weiß
        // der Wächter trotzdem Bescheid
        manualActive = true
        store.isOwned = true
        var firstError: String?
        for fan in 0..<count {
            do {
                try hardware.setManual(fan: fan, percent: percent)
            } catch {
                firstError = firstError ?? "\(error)"
            }
        }
        // Halb umgestellt ist schlechter als gar nicht: alles an macOS zurück
        if firstError != nil { _ = setAuto() }
        return firstError
    }

    public func setAuto() -> String? {
        let count = hardware.fanCount
        // Ohne lesbare Lüfterzahl ist nichts zurückgestellt — später erneut
        if count == 0, manualActive { return "Lüfter nicht lesbar" }
        var firstError: String?
        for fan in 0..<count {
            do {
                try hardware.setAuto(fan: fan)
            } catch {
                firstError = firstError ?? "\(error)"
            }
        }
        if firstError == nil {
            manualActive = false
            store.isOwned = false
        }
        return firstError
    }

    /// Vor dem Ende des Helpers (Update, Abmelden, Herunterfahren): Lüfter
    /// zurückgeben, falls floosh sie hat — danach könnte es niemand mehr.
    public func shutdown() {
        if manualActive { _ = setAuto() }
    }

    public func ping(now: TimeInterval) {
        lastContact = now
    }

    /// Regelmäßig aufrufen; `true`, wenn die Frist abgelaufen war und die
    /// Lüfter zurückgegeben werden sollten (bei Fehler folgt der nächste Versuch).
    @discardableResult
    public func watchdogTick(now: TimeInterval) -> Bool {
        guard manualActive, now - lastContact > timeout else { return false }
        _ = setAuto()
        return true
    }
}
