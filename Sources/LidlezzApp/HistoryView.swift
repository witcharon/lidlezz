import Charts
import SwiftUI
import LidlezzCore

/// The last day of battery and the runs behind it.
struct HistoryView: View {
    @EnvironmentObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Card { BatteryChart(samples: model.samples, floor: model.batteryFloor) }
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Runs").font(.system(size: 12, weight: .medium))
                        Spacer()
                        Text(week).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                    }
                    if model.runs.isEmpty {
                        Text("Nothing yet. Each time an agent keeps the Mac awake, it gets a line here.")
                            .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(model.runs.prefix(5)) { RunRow(run: $0) }
                }
            }
        }
        .onAppear { model.loadHistory() }
    }

    private var week: String {
        let recent = model.runs.filter { $0.startedAt > Date().addingTimeInterval(-7 * 86400) }
        return recent.isEmpty ? "" : "7 days: \(Guardian.duration(recent.reduce(0) { $0 + $1.seconds })) awake"
    }
}

private struct RunRow: View {
    let run: EmergencyRecord

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Guardian.duration(run.seconds)) · \(run.agentNames)").font(.system(size: 13))
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(run.batterySpent > 0 ? "−\(run.batterySpent)%" : "charger").font(.system(size: 13))
                    .foregroundStyle(run.batterySpent > 0 ? .primary : .secondary)
                if let rate = run.usage?.drainPerHour {
                    Text(String(format: "%.0f%%/h", rate)).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            .fixedSize()
        }
        .monospacedDigit()
        .help("Ended because: \(run.reason)")
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        let day = Calendar.current.isDateInToday(run.startedAt) ? "Today"
            : Calendar.current.isDateInYesterday(run.startedAt) ? "Yesterday"
            : run.startedAt.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "en")))
        var parts = ["\(day) \(run.startedAt.formatted(date: .omitted, time: .shortened))"]
        if let usage = run.usage { parts.append("worked \(Guardian.duration(usage.worked))") }
        parts.append("peak \(Int(run.peakCelsius))°")
        return parts.joined(separator: " · ")
    }
}

/// One line, the battery. The wash under it marks the time Lidlezz held sleep off; a break in the
/// line is the Mac asleep.
private struct BatteryChart: View {
    let samples: [BatterySample]
    let floor: Int
    @State private var hovered: Date?

    private struct Point: Identifiable {
        let sample: BatterySample
        let line: Int
        let hold: Int
        var id: Date { sample.t }
    }

    /// Numbers the unbroken stretches: samples come every five minutes at most while the Mac is awake.
    private var points: [Point] {
        var line = 0, hold = 0
        var out: [Point] = []
        for s in samples {
            if let last = out.last?.sample {
                let asleep = s.t.timeIntervalSince(last.t) > 12 * 60
                if asleep { line += 1 }
                if asleep || s.hold != last.hold { hold += 1 }
            }
            out.append(Point(sample: s, line: line, hold: hold))
        }
        return out
    }

    private var picked: BatterySample? {
        guard let hovered else { return nil }
        let nearest = samples.min { abs($0.t.timeIntervalSince(hovered)) < abs($1.t.timeIntervalSince(hovered)) }
        return nearest.flatMap { abs($0.t.timeIntervalSince(hovered)) < 15 * 60 ? $0 : nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Battery, last 24 hours").font(.system(size: 12, weight: .medium))
                Spacer()
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(Theme.green.opacity(0.35)).frame(width: 10, height: 10)
                    Text("held awake").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            if samples.count < 2 {
                Text("Recording has just started. The line fills in while the Mac is awake.")
                    .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                chart
            }
            Text(readout).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
        }
    }

    private var readout: String {
        guard let s = picked else { return samples.count < 2 ? " " : "Point at the line for details" }
        return "\(s.t.formatted(date: .omitted, time: .shortened)) · \(s.p)% · \(s.ac ? "charger" : String(format: "%.1f W", s.w)) · \(Int(s.c))°"
            + (s.lid ? " · lid closed" : "")
    }

    private var chart: some View {
        let now = Date()
        return Chart {
            ForEach(points.filter(\.sample.hold)) { p in
                AreaMark(x: .value("Time", p.sample.t), y: .value("Battery", p.sample.p), series: .value("Hold", p.hold))
                    .foregroundStyle(Theme.green.opacity(0.22))
            }
            RuleMark(y: .value("Floor", floor))
                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [6, 4])).foregroundStyle(Color.primary.opacity(0.35))
                .annotation(position: .top, alignment: .leading, spacing: 1) {
                    Text("sleep at \(floor)%").font(.system(size: 9)).foregroundStyle(.secondary)
                }
            ForEach(points) { p in
                LineMark(x: .value("Time", p.sample.t), y: .value("Battery", p.sample.p), series: .value("Line", "line \(p.line)"))
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)).foregroundStyle(Theme.green)
            }
            if let s = picked {
                RuleMark(x: .value("Time", s.t)).lineStyle(StrokeStyle(lineWidth: 1)).foregroundStyle(Color.primary.opacity(0.35))
                PointMark(x: .value("Time", s.t), y: .value("Battery", s.p)).symbolSize(60).foregroundStyle(Theme.green)
            }
        }
        .chartXScale(domain: now.addingTimeInterval(-86400)...now)
        .chartYScale(domain: 0...100)
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour, count: 6)) { _ in
                AxisValueLabel(format: .dateTime.hour().minute()).font(.system(size: 9))
            }
        }
        .chartYAxis {
            AxisMarks(values: [0, 50, 100]) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Color.primary.opacity(0.12))
                AxisValueLabel("\(value.as(Int.self) ?? 0)%").font(.system(size: 9))
            }
        }
        .chartXSelection(value: $hovered)
        .chartOverlay { proxy in
            GeometryReader { geo in
                // Selection follows a drag; on a Mac it should follow the pointer.
                Rectangle().fill(.clear).contentShape(Rectangle()).onContinuousHover { phase in
                    guard case .active(let at) = phase, let plot = proxy.plotFrame else { hovered = nil; return }
                    hovered = proxy.value(atX: at.x - geo[plot].origin.x)
                }
            }
        }
        .frame(height: 120)
        .accessibilityLabel("Battery over the last 24 hours, now \(samples.last?.p ?? 0) percent")
    }
}
