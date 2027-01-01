import SwiftUI
import LidlezzCore

/// Grouped by the question each setting answers.
struct SettingsView: View {
    @EnvironmentObject var model: Model

    var body: some View {
        VStack(spacing: 10) {
            Card {
                VStack(alignment: .leading, spacing: 14) {
                    AutoStartRow()
                    IdleTimeoutRow()
                }
            }
            Card { BatteryFloorRow() }
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    RejoinRow()
                    Divider()
                    SwitchRow(title: "Open at login", isOn: $model.openAtLogin)
                }
            }
        }
    }
}

struct AutoStartRow: View {
    @EnvironmentObject var model: Model

    var body: some View {
        SwitchRow(title: "Stay awake while an agent works", isOn: $model.autoStart)
    }
}

/// From a few minutes to two hours. The steps grow with the value: nobody needs to tell
/// 87 minutes from 88, but 5 and 10 are different choices.
struct IdleTimeoutRow: View {
    @EnvironmentObject var model: Model
    static let steps = [3, 5, 10, 15, 20, 30, 45, 60, 90, 120]

    var body: some View {
        let index = Binding<Double>(
            // The command line can set any minute; show the nearest step for those.
            get: { Double(Self.steps.indices.min { abs(Self.steps[$0] - model.idleMinutes) < abs(Self.steps[$1] - model.idleMinutes) }!) },
            set: { model.idleMinutes = Self.steps[Int($0)] })
        SettingSlider(label: "Then wait for the next prompt", value: Self.text(model.idleMinutes),
                      range: 0...Double(Self.steps.count - 1), binding: index,
                      note: model.idleMinutes > 30 ? "Uses battery with nothing running. Still sleeps at \(model.batteryFloor)%." : nil)
            .disabled(!model.autoStart).opacity(model.autoStart ? 1 : 0.5)
    }

    static func text(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }
}

struct BatteryFloorRow: View {
    @EnvironmentObject var model: Model

    var body: some View {
        SettingSlider(label: "Always allow sleep at", value: "\(model.batteryFloor)% battery",
                      range: Double(Settings.batteryFloorRange.lowerBound)...Double(Settings.batteryFloorRange.upperBound),
                      binding: Binding(get: { Double(model.batteryFloor) }, set: { model.batteryFloor = Int($0) }))
    }
}

/// Which saved hotspot to fall back on. "Never" is the default: no network is touched
/// unless the user names one.
struct RejoinRow: View {
    @EnvironmentObject var model: Model
    static let never = ""

    var body: some View {
        HStack {
            Text("Rejoin when offline").font(.system(size: 13))
            Spacer()
            Picker("", selection: $model.rejoinSSID) {
                Text("Never").tag(Self.never)
                Divider()
                ForEach(model.hotspots, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden().frame(maxWidth: 150)
        }
        .onAppear { model.loadNetworks() }
    }
}

struct SettingSlider: View {
    let label: String
    let value: String
    let range: ClosedRange<Double>
    let binding: Binding<Double>
    var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label).font(.system(size: 13))
                Spacer()
                Text(value).font(.system(size: 13, weight: .medium)).monospacedDigit().contentTransition(.numericText())
                    .animation(.snappy(duration: 0.2), value: value)
            }
            // Rounded here, not by the slider: `step:` would draw a row of tick marks.
            Slider(value: Binding(get: { binding.wrappedValue }, set: { binding.wrappedValue = $0.rounded() }), in: range)
                .accessibilityLabel(label).accessibilityValue(value)
            if let note {
                Text(note).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
