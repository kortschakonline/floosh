import SwiftUI
import Charts

/// Ladestand der letzten 24 Stunden: grün am Netzteil, sonst neutral. Wo der
/// Mac schlief, bleibt eine Lücke statt einer erfundenen Linie.
struct BatteryHistorySection: View {
    let history: BatteryHistory
    let size: CardSize

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            PowerSectionHeader(title: "Letzte 24 Stunden", trailing: Self.summary(history))
            if history.points.count < 2 {
                Text("Der Verlauf füllt sich, solange floosh läuft.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                chart
            }
        }
    }

    private var chart: some View {
        let end = history.points.last?.date ?? .now
        let segments = history.segments
        return Chart {
            ForEach(segments) { segment in
                let color: Color = segment.pluggedIn ? .green : .primary.opacity(0.7)
                ForEach(segment.points, id: \.date) { point in
                    AreaMark(x: .value("Zeit", point.date),
                             y: .value("Ladestand", point.percent),
                             series: .value("Abschnitt", segment.id))
                        .foregroundStyle(color.opacity(segment.pluggedIn ? 0.22 : 0.10))
                    LineMark(x: .value("Zeit", point.date),
                             y: .value("Ladestand", point.percent),
                             series: .value("Abschnitt", segment.id))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(color)
                }
            }
        }
        .chartXScale(domain: end.addingTimeInterval(-BatteryHistory.span)...end)
        .chartYScale(domain: 0...100)
        .chartYAxis {
            AxisMarks(position: .trailing, values: [0, 50, 100]) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(.primary.opacity(0.15))
                AxisValueLabel {
                    if let percent = value.as(Int.self) { Text("\(percent) %").font(.system(size: 9)) }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: Self.hourMarks(until: end)) { value in
                AxisValueLabel(anchor: .top) {
                    if let date = value.as(Date.self) {
                        Text(date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                            .font(.system(size: 9))
                            .fixedSize()
                    }
                }
            }
        }
        .chartLegend(.hidden)
        .frame(height: size.chartHeight + 24)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Ladestand der letzten 24 Stunden")
        .accessibilityValue(Self.summary(history) ?? "\(history.points.last?.percent ?? 0) Prozent")
        .help("Grün: am Netzteil. Lücken: Der Mac schlief oder floosh lief nicht.")
    }

    /// 0, 6, 12 und 18 Uhr, ohne die Ränder: Dort würde die Uhrzeit abgeschnitten.
    static func hourMarks(until end: Date, calendar: Calendar = .current) -> [Date] {
        let margin: TimeInterval = 75 * 60
        let start = end.addingTimeInterval(-BatteryHistory.span)
        return [-1, 0].flatMap { day -> [Date] in
            guard let base = calendar.date(byAdding: .day, value: day, to: calendar.startOfDay(for: end)) else { return [] }
            return [0, 6, 12, 18].compactMap { calendar.date(bySettingHour: $0, minute: 0, second: 0, of: base) }
        }
        .filter { $0 > start.addingTimeInterval(margin) && $0 < end.addingTimeInterval(-margin) }
    }

    /// „seit 2:10 h ohne Netzteil, −18 %“
    static func summary(_ history: BatteryHistory) -> String? {
        guard let since = history.sinceSwitch, since.duration >= 60 else { return nil }
        let time = BatteryCard.duration(Int(since.duration / 60))
        let sign = since.change > 0 ? "+" : since.change < 0 ? "−" : "±"
        return "seit \(time) \(since.pluggedIn ? "am" : "ohne") Netzteil, \(sign)\(abs(since.change)) %"
    }
}

/// Die Apps mit dem höchsten Prozessor-Verbrauch.
struct ConsumersSection: View {
    let monitor: PowerMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            PowerSectionHeader(title: "Stromfresser", trailing: "nur Prozessor")
                .help("Mittlerer Prozessor-Verbrauch deiner Apps. Grafik, Bildschirm und Systemdienste sind nicht enthalten.")
            if monitor.consumers.isEmpty {
                Text("Gerade braucht keine App nennenswert Strom.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            ForEach(monitor.consumers) { app in
                PowerRow(name: app.name, value: "\(BatteryCard.format(app.watts)) W") {
                    Image(nsImage: monitor.icon(for: app))
                        .resizable()
                        .frame(width: 15, height: 15)
                }
            }
        }
    }
}

/// Akkus von Maus, Tastatur, Kopfhörern – der leerste zuerst.
struct AccessoriesSection: View {
    let accessories: [AccessoryBattery]
    var showsHeader = true

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if showsHeader { PowerSectionHeader(title: "Zubehör") }
            ForEach(accessories) { item in
                PowerRow(name: item.name, value: "\(item.percent) %", isWarning: item.isLow) {
                    Image(systemName: item.symbol)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(width: 15)
                } badge: {
                    if item.isCharging {
                        Image(systemName: "bolt.fill").foregroundStyle(.green)
                            .accessibilityLabel("lädt")
                    } else if item.isLow {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            .accessibilityLabel("fast leer")
                    }
                }
            }
        }
    }
}

// MARK: - Bausteine

private struct PowerSectionHeader: View {
    let title: String
    var trailing: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let trailing {
                Text(trailing)
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .minimumScaleFactor(0.85)
            }
        }
        .lineLimit(1)
    }
}

private struct PowerRow<Icon: View, Badge: View>: View {
    let name: String
    let value: String
    var isWarning = false
    @ViewBuilder var icon: Icon
    @ViewBuilder var badge: Badge

    init(name: String, value: String, isWarning: Bool = false,
         @ViewBuilder icon: () -> Icon, @ViewBuilder badge: () -> Badge = { EmptyView() }) {
        self.name = name
        self.value = value
        self.isWarning = isWarning
        self.icon = icon()
        self.badge = badge()
    }

    var body: some View {
        HStack(spacing: 7) {
            icon
            Text(name)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            badge.font(.system(size: 9))
            Text(value)
                .fontWeight(.semibold)
                .monospacedDigit()
                .foregroundStyle(isWarning ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
    }
}
