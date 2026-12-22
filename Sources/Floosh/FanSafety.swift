import Foundation

/// Zustand der Verbindung zum Lüfter-Helper. Ein einzelner Fehler (Helper
/// startet gerade neu) ist noch keine kaputte Registrierung — erst zwei in
/// Folge gelten als solche, und auch dann wird weiter versucht.
struct HelperLink: Equatable {
    static let failuresUntilStale = 2

    private(set) var failures = 0
    private(set) var retryAt = Date.distantPast

    var isStale: Bool { failures >= Self.failuresUntilStale }

    mutating func failed(now: Date) {
        failures += 1
        retryAt = now.addingTimeInterval(isStale ? 30 : 5)
    }

    /// Der Helper hat geantwortet, konnte den Befehl aber nicht ausführen.
    mutating func rejected(now: Date) {
        failures = 0
        retryAt = now.addingTimeInterval(10)
    }

    mutating func succeeded() { self = HelperLink() }

    func mayRetry(now: Date) -> Bool { now >= retryAt }
}

/// Fehlt der Temperaturwert länger als `grace`, darf floosh die Lüfter nicht
/// blind auf der letzten Drehzahl halten.
struct SensorWatch: Equatable {
    static let grace: TimeInterval = 10
    private var missingSince: Date?

    /// `true`, sobald der Sensor als ausgefallen gilt.
    mutating func isLost(hasValue: Bool, now: Date) -> Bool {
        guard !hasValue else { missingSince = nil; return false }
        let since = missingSince ?? now
        missingSince = since
        return now.timeIntervalSince(since) >= Self.grace
    }
}

/// Hitzeschutz mit Hysterese: über `on` (länger als `delay`) an, ab `off`
/// wieder aus.
struct HeatGuard: Equatable {
    static let delay: TimeInterval = 5

    private(set) var isActive = false
    private var aboveSince: Date?

    /// `canStart`: Helper bereit — sonst wird weiter gewartet.
    mutating func update(temp: Double, on: Double, off: Double, canStart: Bool, now: Date) {
        if isActive {
            if temp <= off { reset() }
            return
        }
        guard temp >= on else { aboveSince = nil; return }
        let since = aboveSince ?? now
        aboveSince = since
        if canStart, now.timeIntervalSince(since) >= Self.delay { isActive = true }
    }

    mutating func reset() { self = HeatGuard() }
}
