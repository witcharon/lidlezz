import Foundation

/// One stretch of holding sleep off. Every run goes into the history; one that Lidlezz had to end by
/// forcing sleep is also kept as the last emergency, shown on the next launch or wake.
public struct EmergencyRecord: Codable, Identifiable {
    public var reason: String
    public var peakCelsius: Double
    public var startedAt: Date
    public var endedAt: Date
    public var batteryStart: Int
    public var batteryEnd: Int
    public var sessions: [Session]
    /// Missing in runs recorded before v0.4.0.
    public var usage: RunUsage?

    public var id: Date { startedAt }
    public var seconds: TimeInterval { endedAt.timeIntervalSince(startedAt) }

    public var agentNames: String {
        let names = Array(Set(sessions.map(\.agentName))).sorted()
        return names.isEmpty ? "By hand" : names.joined(separator: ", ")
    }

    /// Only Claude Code can be picked up again from the command line, and its id is stored
    /// namespaced ("claude:<uuid>"), so the prefix comes off before the command is shown.
    public var resumeCommand: String? {
        guard let s = claudeSession else { return nil }
        return "claude --resume \(Shell.quoted(s.id.split(separator: ":").last.map(String.init) ?? s.id))"
    }

    /// The same, from that session's own directory.
    public var resumeInDirectoryCommand: String? {
        guard let s = claudeSession, let resume = resumeCommand else { return nil }
        return s.cwd.isEmpty ? resume : "cd \(Shell.quoted(s.cwd)) && \(resume)"
    }

    private var claudeSession: Session? { sessions.first { ($0.agent ?? "claude") == "claude" } }

    /// "47m · peak 71° · 12% battery used"
    public var summary: String {
        "\(Guardian.duration(seconds)) · peak \(Int(peakCelsius))° · \(batterySpent)% battery used"
    }

    /// Percentage points drained. Old runs only know the two ends, so charging in between hides some.
    public var batterySpent: Int { usage?.drained ?? max(0, batteryStart - batteryEnd) }

    func withoutPrompts() -> EmergencyRecord {
        var copy = self
        for i in copy.sessions.indices { copy.sessions[i].prompt = "" }
        return copy
    }

    private static let file = AppDir.url.appendingPathComponent("last-emergency.json")

    public func save() {
        if let data = try? History.encoder.encode(self) { try? data.write(to: Self.file, options: .atomic) }
    }

    public static func load() -> EmergencyRecord? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? History.decoder.decode(EmergencyRecord.self, from: data)
    }

    public static func clear() { try? FileManager.default.removeItem(at: file) }
}

/// Where the time and the battery of one run went, added up tick by tick.
public struct RunUsage: Codable, Equatable {
    /// Seconds with an agent busy; the rest of the run was the idle wait or a manual hold.
    public var worked = 0.0
    public var lidClosed = 0.0
    public var onBattery = 0.0
    /// Seconds the Mac slept even though the run was on, which should not happen.
    public var slept = 0.0
    /// Percentage points lost while on battery, whatever was charged back in between.
    public var drained = 0

    public init() {}

    /// Ticks are seconds apart; a longer silence means the Mac was asleep.
    static let sleepGap: TimeInterval = 60

    mutating func add(_ elapsed: TimeInterval, busy: Bool, lidClosed: Bool, battery: Battery?, previousPercent: Int?) {
        if let now = battery, !now.onAC, let before = previousPercent { drained += max(0, before - now.percent) }
        guard elapsed < Self.sleepGap else { slept += elapsed; return }
        if busy { worked += elapsed }
        if lidClosed { self.lidClosed += elapsed }
        if battery?.onAC == false { onBattery += elapsed }
    }

    /// Percent per hour, once there is enough of a run on battery to say.
    public var drainPerHour: Double? { onBattery >= 600 ? Double(drained) / (onBattery / 3600) : nil }
}
