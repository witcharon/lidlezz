import SwiftUI
import LidlezzCore

enum PanelTab: String, CaseIterable {
    case now = "Now", history = "History", settings = "Settings"
}

/// The menu bar popover: what is happening, what happened, and the few things to choose.
struct StatusPanel: View {
    @EnvironmentObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            TabPicker(selection: $model.tab)
            switch model.tab {
            case .now: NowView()
            case .history: HistoryView()
            case .settings: SettingsView()
            }
            footer
        }
        .padding(16)
        .frame(width: 340)
    }

    private var header: some View {
        HStack(spacing: 10) {
            IconTile(size: 34)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    PulseDot(color: model.stateColor, pulsing: !model.snap.busyAgents.isEmpty && model.snap.guarding)
                    Text(model.headline).font(.system(size: 14, weight: .semibold))
                }
                Text(model.subline).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            menu
        }
    }

    private var menu: some View {
        Menu {
            Button("Agents and permissions…") { model.showOnboarding() }
            if model.canSelfUpdate { Button("Check for updates…") { model.checkForUpdateNow() } }
            Divider()
            Button("Copy bug report") { model.copyReport() }
            Button("Show log in Finder") { model.showLog() }
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 15)).foregroundStyle(.secondary)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("More")
    }

    private var footer: some View {
        VStack(spacing: 10) {
            if let version = model.updateAvailable {
                Button("Lidlezz \(version) is out. Copy the brew command") { model.copyBrewCommand() }
                    .foregroundStyle(Color.accentColor).frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                Link("Donate", destination: Site.donate)
                Spacer()
                Text(model.toast ?? model.versionText).foregroundStyle(.tertiary).contentTransition(.opacity)
                    .animation(.easeOut(duration: 0.2), value: model.toast)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.secondary)
    }
}

/// A segmented control whose selection slides.
private struct TabPicker: View {
    @Binding var selection: PanelTab
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(PanelTab.allCases, id: \.self) { tab in
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { selection = tab }
                } label: {
                    Text(tab.rawValue).font(.system(size: 12, weight: .medium))
                        .foregroundStyle(selection == tab ? .primary : .secondary)
                        .frame(maxWidth: .infinity).padding(.vertical, 5)
                        .background {
                            if selection == tab {
                                RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.12))
                                    .matchedGeometryEffect(id: "tab", in: space)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == tab ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - Now

private struct NowView: View {
    @EnvironmentObject var model: Model
    private var snap: Snapshot { model.snap }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let problem = model.helperProblem { helperWarning(problem) }
            VitalsCard()
            if let until = snap.idleUntil { IdleWaitCard(until: until) }
            agents
            Card {
                SwitchRow(title: "Keep awake for \(Int(Model.manualHours)) hours",
                          detail: model.manualHold ? "\(model.manualLeft) left, then it turns itself off" : "For tools that can't report their own work",
                          isOn: Binding(get: { model.manualHold }, set: { model.setManualHold($0) }))
            }
        }
        .animation(.snappy(duration: 0.25), value: snap.sessions.map(\.id))
        .animation(.snappy(duration: 0.25), value: snap.idleUntil == nil)
    }

    private func helperWarning(_ text: String) -> some View {
        Card {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.orange)
                Text(text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Fix") { model.showOnboarding() }.controlSize(.small)
            }
        }
    }

    private var agents: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                if snap.sessions.isEmpty {
                    Text("No agent sessions. One shows up here as soon as it starts working.")
                        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(snap.sessions.prefix(4)) { SessionRow(session: $0).transition(.opacity) }
                if snap.sessions.count > 4 {
                    Text("and \(snap.sessions.count - 4) more").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                if snap.lidMode {
                    Divider()
                    Label(throttleNote, systemImage: "tortoise.fill").font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var throttleNote: String {
        let paused = snap.paused.filter { $0 != Guardian.lowPowerLabel }
        var text = "\(snap.processes.count) processes on efficiency cores"
        if snap.paused.contains(Guardian.lowPowerLabel) { text += ", Low Power Mode on" }
        if !paused.isEmpty { text += ". Paused: " + paused.joined(separator: ", ") }
        return text
    }
}

/// Temperature, battery and draw, with the temperature's two limits drawn to scale below.
private struct VitalsCard: View {
    @EnvironmentObject var model: Model
    private var snap: Snapshot { model.snap }
    private var soc: Double { snap.soc ?? 0 }

    var body: some View {
        Card {
            VStack(spacing: 12) {
                HStack(alignment: .top, spacing: 0) {
                    stat("Temperature", snap.soc.map { String(format: "%.0f°", $0) } ?? "n/a", temperatureNote)
                    stat("Battery", snap.battery.map { "\($0.percent)%" } ?? "n/a", batteryNote)
                    stat("Power", power, snap.lidMode ? "throttled" : "full speed")
                }
                temperatureBar
            }
        }
        .animation(.smooth(duration: 0.5), value: soc.rounded())
    }

    private func stat(_ label: String, _ value: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 22, weight: .semibold)).kerning(-0.4).contentTransition(.numericText())
            Text(note).font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var temperatureNote: String {
        soc >= Guardian.sleepCelsius ? "too hot" : soc >= Guardian.warnCelsius ? "running warm" : "cool enough"
    }

    private var batteryNote: String {
        guard let b = snap.battery else { return "" }
        if b.onAC { return b.charging ? "charging" : "on the charger" }
        if let hours = b.hoursLeft(to: model.batteryFloor, drawing: snap.averageWatts) {
            return "\(model.batteryFloor)% in ~\(hours >= 1 ? "\(Int(hours.rounded()))h" : "\(max(1, Int(hours * 60)))m")"
        }
        return "sleeps at \(model.batteryFloor)%"
    }

    private var power: String {
        guard let b = snap.battery, !b.onAC else { return "AC" }
        return String(format: "%.1f W", b.watts)
    }

    private static let scale = 40.0...100.0
    private func position(_ celsius: Double) -> Double {
        min(1, max(0, (celsius - Self.scale.lowerBound) / (Self.scale.upperBound - Self.scale.lowerBound)))
    }

    private var temperatureBar: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Capsule().fill(Color.primary.opacity(0.08)).frame(height: 6)
                Capsule().fill(Theme.temperature(soc)).frame(width: max(6, geo.size.width * position(soc)), height: 6)
                limit("\(Int(Guardian.warnCelsius))° warns", at: Guardian.warnCelsius, width: geo.size.width, trailing: true)
                limit("\(Int(Guardian.sleepCelsius))° sleeps", at: Guardian.sleepCelsius, width: geo.size.width, trailing: false)
            }
        }
        .frame(height: 22)
        .accessibilityHidden(true)
    }

    /// The two limits sit close together, so one label ends at its mark and the other starts there.
    private func limit(_ text: String, at celsius: Double, width: CGFloat, trailing: Bool) -> some View {
        let x = width * position(celsius)
        return ZStack(alignment: .topLeading) {
            Rectangle().fill(Color.primary.opacity(0.45)).frame(width: 1, height: 6).offset(x: x)
            Text(text).font(.system(size: 10)).foregroundStyle(.secondary).fixedSize()
                .frame(width: width, alignment: .trailing)
                .offset(x: trailing ? x - width + 4 : 0, y: 9)
        }
    }
}

/// The grace period between two prompts, with a way out of it: it can be two hours long.
private struct IdleWaitCard: View {
    @EnvironmentObject var model: Model
    let until: Date

    var body: some View {
        let left = max(0, until.timeIntervalSinceNow)
        Card {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Sleep allowed in \(Guardian.duration(left + 59))").font(.system(size: 13)).monospacedDigit()
                    GeometryReader { geo in
                        Capsule().fill(Color.primary.opacity(0.08))
                        Capsule().fill(Color.accentColor)
                            .frame(width: max(4, geo.size.width * min(1, left / (Double(model.idleMinutes) * 60))))
                    }
                    .frame(height: 4)
                }
                Button("Allow now") { model.endIdleWait() }.controlSize(.small)
                    .help("Stop waiting for the next prompt and let the Mac sleep")
            }
        }
    }
}

private struct SessionRow: View {
    let session: Session

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            PulseDot(color: session.working ? Theme.green : session.waiting ? Theme.orange : Color.secondary.opacity(0.5),
                     pulsing: session.working)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(state).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                }
                if !session.prompt.isEmpty {
                    Text(session.prompt).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .help("\(session.agentName) in \(session.label)")
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        let folder = (session.cwd as NSString).lastPathComponent
        return folder.isEmpty ? session.agentName : "\(folder) · \(session.agentName)"
    }

    private var state: String {
        if session.waiting { return "usage limit" }
        if session.working { return session.toolCalls == 0 ? "working" : "\(session.toolCalls) tool calls" }
        return "idle \(Guardian.duration(Date().timeIntervalSince(session.updatedAt)))"
    }
}
