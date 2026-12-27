import AppKit
import Darwin
import IOKit.ps

/// Akkus angeschlossener Geräte (Maus, Tastatur, Kopfhörer …).
struct AccessoryBattery: Identifiable, Equatable {
    let id: String
    let name: String
    let percent: Int
    let isCharging: Bool
    let symbol: String
    /// Ab hier warnt auch macOS.
    let isLow: Bool

    init?(_ info: [String: Any]) {
        guard let raw = (info[kIOPSNameKey] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let current = (info[kIOPSCurrentCapacityKey] as? NSNumber)?.intValue else { return nil }
        let maximum = (info[kIOPSMaxCapacityKey] as? NSNumber)?.intValue ?? 100
        guard maximum > 0, current >= 0 else { return nil }
        name = raw
        percent = min(100, Int((Double(current) / Double(maximum) * 100).rounded()))
        isCharging = info[kIOPSIsChargingKey] as? Bool ?? false
        let warnLevel = (info["Low Warn Level"] as? NSNumber)?.intValue ?? 20
        isLow = !isCharging && percent <= warnLevel
        symbol = Self.symbol(category: info["Accessory Category"] as? String ?? "", name: raw)
        id = (info["Accessory Identifier"] as? String).map { "\($0)-\(raw)" }
            ?? (info[kIOPSPowerSourceIDKey] as? NSNumber)?.stringValue ?? raw
    }

    /// Der Name geht vor: macOS führt etwa Keychron-Tastaturen als „Mouse“.
    static func symbol(category: String, name: String) -> String {
        let name = name.lowercased(), category = category.lowercased()
        if name.contains("keychron") || name.contains("keyboard") || name.contains("tastatur") { return "keyboard" }
        if name.contains("airpods max") { return "airpods.max" }
        if name.contains("airpods pro") { return "airpods.pro" }
        if name.contains("airpods") { return "airpods" }
        if name.contains("trackpad") || category.contains("trackpad") { return "rectangle.and.hand.point.up.left" }
        if category.contains("keyboard") { return "keyboard" }
        if category.contains("mouse") { return "computermouse" }
        if category.contains("head") || category.contains("audio") || category.contains("speaker") { return "headphones" }
        if category.contains("game") { return "gamecontroller" }
        return "dot.radiowaves.left.and.right"
    }
}

enum AccessorySampler {
    private typealias CopyByType = @convention(c) (Int32) -> Unmanaged<CFTypeRef>?

    /// Nicht in den Headern, aber derselbe Weg wie `pmset -g accps`. Fehlt die
    /// Funktion in einem künftigen macOS, gibt es einfach keine Geräte.
    private static let copyByType: CopyByType? = {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY),
              let symbol = dlsym(handle, "IOPSCopyPowerSourcesByType") else { return nil }
        return unsafeBitCast(symbol, to: CopyByType.self)
    }()
    private static let accessories: Int32 = 4

    static func sample() -> [AccessoryBattery] {
        guard let blob = copyByType?(accessories)?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return [] }
        return list.compactMap { source in
            (IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any])
                .flatMap(AccessoryBattery.init)
        }
        // Leerster zuerst: Darum geht es beim Hinsehen
        .sorted { ($0.percent, $0.name) < ($1.percent, $1.name) }
    }
}

/// Eine App mit ihrem mittleren Prozessor-Verbrauch.
struct AppPower: Identifiable, Equatable {
    /// Pfad der App bzw. des Programms
    let id: String
    let watts: Double

    var name: String {
        let last = (id as NSString).lastPathComponent
        return last.hasSuffix(".app") ? String(last.dropLast(4)) : last
    }
}

/// Energie je App aus den Zählern des Kernels (`ri_energy_nj`), ohne Root.
/// Lesbar sind nur eigene Prozesse, gezählt wird nur der Prozessor: Grafik,
/// Bildschirm und Systemdienste fehlen. Intel-Macs liefern durchgehend 0.
final class EnergySampler {

    private struct Counter { var start: UInt64; var energy: UInt64 }

    private var previous: [pid_t: Counter] = [:]
    private var previousTime: TimeInterval?
    private var paths: [pid_t: (start: UInt64, app: String)] = [:]
    /// Geglättet, damit die Liste nicht bei jeder Messung umspringt
    private var smoothed: [String: Double] = [:]

    func sample(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> [AppPower] {
        let counters = Self.read()
        defer { previous = counters; previousTime = now }
        guard let last = previousTime, now - last > 0.5 else { return [] }
        let seconds = now - last

        var watts: [String: Double] = [:]
        for (pid, counter) in counters {
            guard let before = previous[pid], before.start == counter.start,
                  counter.energy > before.energy else { continue }
            let value = Double(counter.energy - before.energy) / 1e9 / seconds
            guard value > 0.001 else { continue }
            watts[app(pid, start: counter.start), default: 0] += value
        }
        paths = paths.filter { counters[$0.key]?.start == $0.value.start }
        smoothed = Self.smooth(smoothed, with: watts)
        return Self.top(smoothed)
    }

    static func smooth(_ old: [String: Double], with new: [String: Double]) -> [String: Double] {
        // Erste Messung ungeglättet übernehmen
        guard !old.isEmpty else { return new }
        var result: [String: Double] = [:]
        for key in Set(old.keys).union(new.keys) {
            let value = 0.6 * (old[key] ?? 0) + 0.4 * (new[key] ?? 0)
            if value > 0.005 { result[key] = value }
        }
        return result
    }

    /// Die drei größten ab 0,1 W; darunter ist nichts ein Stromfresser.
    static func top(_ watts: [String: Double], limit: Int = 3) -> [AppPower] {
        watts.filter { $0.value >= 0.1 }
            .map { AppPower(id: $0.key, watts: $0.value) }
            .sorted { ($1.watts, $0.id) < ($0.watts, $1.id) }
            .prefix(limit).map { $0 }
    }

    /// Hilfsprozesse zur App zählen: das äußerste `.app` im Pfad.
    static func appPath(for path: String) -> String {
        guard let range = path.range(of: ".app/") else { return path }
        return String(path[..<range.lowerBound]) + ".app"
    }

    private func app(_ pid: pid_t, start: UInt64) -> String {
        if let known = paths[pid], known.start == start { return known.app }
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        let app = length > 0 ? Self.appPath(for: String(cString: buffer)) : "Prozess \(pid)"
        paths[pid] = (start, app)
        return app
    }

    private static func read() -> [pid_t: Counter] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [:] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var result: [pid_t: Counter] = [:]
        for pid in pids.prefix(Int(max(filled, 0))) where pid > 0 {
            var info = rusage_info_v6()
            let status = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V6, $0)
                }
            }
            if status == 0 { result[pid] = Counter(start: info.ri_proc_start_abstime, energy: info.ri_energy_nj) }
        }
        return result
    }
}
