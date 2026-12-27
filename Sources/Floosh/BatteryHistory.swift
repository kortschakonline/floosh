import Foundation

/// Ladestand der letzten 24 Stunden, ein Messpunkt alle zwei Minuten.
/// Reine Werte ohne Uhr und Speicher, damit sich alles testen lässt.
struct BatteryHistory: Codable, Equatable {

    struct Point: Codable, Equatable {
        var date: Date
        var percent: Int
        var pluggedIn: Bool
    }

    /// Zusammenhängendes Stück mit gleicher Stromquelle. An einer Lücke
    /// (Ruhezustand, floosh beendet) beginnt ein neues.
    struct Segment: Identifiable, Equatable {
        var id: Date { points[0].date }
        var pluggedIn: Bool
        var points: [Point]
    }

    static let span: TimeInterval = 24 * 3600
    static let step: TimeInterval = 120
    static let gap: TimeInterval = 10 * 60

    private(set) var points: [Point] = []

    /// Nimmt einen Punkt auf, wenn der letzte alt genug ist oder die
    /// Stromquelle gewechselt hat. `true`, wenn sich etwas geändert hat.
    @discardableResult
    mutating func record(percent: Int, pluggedIn: Bool, at date: Date) -> Bool {
        if let last = points.last {
            // Uhr zurückgestellt: Punkte aus der Zukunft würden alles blockieren
            if date < last.date { points.removeAll { $0.date >= date } }
            if let last = points.last, last.pluggedIn == pluggedIn,
               date.timeIntervalSince(last.date) < Self.step { return false }
        }
        points.append(Point(date: date, percent: min(max(percent, 0), 100), pluggedIn: pluggedIn))
        prune(now: date)
        return true
    }

    mutating func prune(now: Date) {
        points.removeAll { now.timeIntervalSince($0.date) > Self.span }
    }

    var segments: [Segment] {
        var result: [Segment] = []
        for point in points {
            if let last = result.last?.points.last {
                let hasGap = point.date.timeIntervalSince(last.date) > Self.gap
                if !hasGap, last.pluggedIn == point.pluggedIn {
                    result[result.count - 1].points.append(point)
                    continue
                }
                // Wechsel ohne Lücke: Linie bis zum neuen Punkt durchziehen
                if !hasGap { result[result.count - 1].points.append(point) }
            }
            result.append(Segment(pluggedIn: point.pluggedIn, points: [point]))
        }
        return result
    }

    /// Seit dem letzten Wechsel der Stromquelle: Dauer und Änderung in
    /// Prozentpunkten. `nil`, wenn der Wechsel nicht im Verlauf liegt, denn
    /// dann wäre die Dauer nur geraten.
    var sinceSwitch: (duration: TimeInterval, change: Int, pluggedIn: Bool)? {
        guard let last = points.last,
              let index = points.lastIndex(where: { $0.pluggedIn != last.pluggedIn }) else { return nil }
        let start = points[index + 1]
        return (last.date.timeIntervalSince(start.date), last.percent - start.percent, last.pluggedIn)
    }
}
