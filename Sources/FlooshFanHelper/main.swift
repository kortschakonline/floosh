import Foundation
#if canImport(FlooshShared)
import FlooshShared
#endif

/// Privilegierter Lüfter-Helper von floosh.
///
/// Läuft als LaunchDaemon (Root), lauscht auf dem Mach-Service
/// `digital.jrn.floosh.fanhelper` und führt ausschließlich die zwei
/// SMC-Schreiboperationen aus, die die App nicht selbst darf:
/// Lüfter auf feste Drehzahl stellen und zurück auf Automatik.
///
/// Sicherheitsnetz: Ohne Lebenszeichen der App fällt der Manuell-Modus nach
/// drei Minuten auf die Systemregelung zurück — auch dann, wenn der Helper
/// zwischendurch selbst neu gestartet ist. Die Logik steckt in
/// `FanControlCore` (FlooshShared) und ist dort getestet.
final class FanHelper: NSObject, NSXPCListenerDelegate, FlooshFanHelperProtocol {

    private let queue = DispatchQueue(label: "digital.jrn.floosh.fanhelper.smc")
    private let core: FanControlCore?
    private var watchdog: DispatchSourceTimer?
    private var termination: DispatchSourceSignal?

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    override init() {
        core = SMCConnection().map {
            FanControlCore(hardware: SMCFanHardware(smc: $0), store: FileOwnershipStore(), now: Self.now)
        }
        super.init()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 30, repeating: 30)
        timer.setEventHandler { [weak self] in
            if self?.core?.watchdogTick(now: Self.now) == true {
                NSLog("floosh-fanhelper: kein Lebenszeichen der App — Lüfter zurück auf Automatik")
            }
        }
        timer.resume()
        watchdog = timer

        // launchd beendet den Helper beim Abmelden oder Neuregistrieren mit
        // SIGTERM — ohne das bliebe der Lüfter auf der letzten Drehzahl stehen
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: queue)
        source.setEventHandler { [weak self] in
            self?.core?.shutdown()
            exit(0)
        }
        source.resume()
        termination = source
    }

    // MARK: FlooshFanHelperProtocol

    func setManual(percent: Double, reply: @escaping @Sendable (String?) -> Void) {
        queue.async { [self] in
            guard let core else { reply("Keine SMC-Verbindung"); return }
            reply(core.setManual(percent: percent, now: Self.now))
        }
    }

    func setAuto(reply: @escaping @Sendable (String?) -> Void) {
        queue.async { [self] in
            guard let core else { reply("Keine SMC-Verbindung"); return }
            reply(core.setAuto())
        }
    }

    func ping() {
        queue.async { [self] in core?.ping(now: Self.now) }
    }

    func version(reply: @escaping @Sendable (Int) -> Void) {
        reply(fanHelperVersion)
    }

    // MARK: NSXPCListenerDelegate

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: FlooshFanHelperProtocol.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }
}

let helper = FanHelper()
let listener = NSXPCListener(machServiceName: fanHelperMachName)
// Nur floosh selbst annehmen, bei Developer-ID-Signatur nur vom selben Team
do {
    listener.setConnectionCodeSigningRequirement(try CallerRequirement.forCurrentProcess())
} catch {
    // Ohne Prüfung keine Verbindungen: Die Lüfter bleiben bei macOS
    NSLog("floosh-fanhelper: eigene Signatur nicht lesbar (\(error)) — Abbruch")
    exit(1)
}
listener.delegate = helper
listener.resume()
RunLoop.main.run()
