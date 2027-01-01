import Foundation

/// Everything a bug report needs, as text to paste. Nothing in it says what the agents were asked.
public enum Report {
    public static func text() -> String {
        var out = ["Lidlezz report, \(Date().ISO8601Format())", ""]
        func add(_ name: String, _ value: Any) { out.append(name.padding(toLength: 16, withPad: " ", startingAt: 0) + "\(value)") }

        let os = ProcessInfo.processInfo.operatingSystemVersionString
        let battery = Power.battery()
        add("version", version)
        add("mac", "\(hardwareModel()), macOS \(os)")
        add("helper", Helper.state())
        add("sleep disabled", Power.sleepDisabled())
        add("held awake by", Power.idleSleepBlockers().sorted().joined(separator: ", "))
        add("lid", Power.lidClosed() ? "closed" : "open")
        add("monitor", Power.externalDisplayConnected() ? "external" : "none")
        add("battery", battery.map { "\($0.percent)%, \($0.onAC ? "charger" : String(format: "%.1f W", $0.watts)), \(Power.batteryHealth())" } ?? "none")
        add("soc", Thermal.socCelsius().map { "\(Int($0))°" } ?? "no sensor found")
        add("settings", "automatic \(Settings.autoStart ? "on" : "off"), sleep at \(Settings.batteryFloor)%, "
            + "idle \(Settings.idleMinutes) min, rejoin \(Settings.rejoinSSID.isEmpty ? "off" : "on"), login \(Settings.openAtLogin ? "on" : "off")")
        add("agents", Agents.present().map { "\($0.name) \(!$0.canReportActivity ? "(manual)" : Agents.isWired($0) ? "connected" : "NOT connected")" }
            .joined(separator: ", "))
        add("sessions", Sessions.active().map { "\($0.agentName) \($0.working ? "working" : $0.waiting ? "waiting" : "idle")" }
            .joined(separator: ", "))

        out += ["", "Last runs"] + History.runs(10).map(runLine)
        out += ["", "Last events"] + Log.tail(80)
        return out.joined(separator: "\n") + "\n"
    }

    /// "2026-12-31 01:29  1h 21m  worked 48m  62% → 39%  peak 71°  no agent is working"
    public static func runLine(_ r: EmergencyRecord) -> String {
        let start = r.startedAt.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
                                                    timeZone: .current, calendar: .current))
        var parts = [start, Guardian.duration(r.seconds)]
        if let u = r.usage {
            parts.append("worked \(Guardian.duration(u.worked))")
            if u.lidClosed >= 60 { parts.append("lid closed \(Guardian.duration(u.lidClosed))") }
            if u.slept > 0 { parts.append("SLEPT \(Guardian.duration(u.slept))") }
            if let rate = u.drainPerHour { parts.append(String(format: "%.0f%%/h", rate)) }
        }
        return (parts + ["\(r.batteryStart)% → \(r.batteryEnd)%", "peak \(Int(r.peakCelsius))°", r.reason]).joined(separator: "  ")
    }

    /// The CLI sits next to the app's executable, so both read the same Info.plist.
    public static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "development build"
    }

    private static func hardwareModel() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var name = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &name, &size, nil, 0)
        return String(cString: name)
    }
}
