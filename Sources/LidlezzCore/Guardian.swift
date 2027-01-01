import Foundation

public enum Notice {
    case warm(Double)
    case batteryLow(Int)
    case emergency(String)
    case limitWait
    case updateAvailable(String)
    case rejoined(String)
    /// `pmset disablesleep` is on and the helper that would turn it off is not answering.
    case sleepStuck
}

public struct Snapshot {
    public var soc: Double?
    public var battery: Battery?
    public var lidClosed = false
    public var processes: [ProcessEntry] = []
    public var sessions: [Session] = []
    /// Sleep is being held off right now.
    public var guarding = false
    public var startedAt: Date?
    /// Set while the user asked for the Mac to stay awake regardless of what the agents report.
    public var manualUntil: Date?
    /// Nothing is working and sleep is only held for the next prompt, until then.
    public var idleUntil: Date?
    /// Why sleep is held off, for the panel's status line.
    public var holdReason = ""
    public var lidMode = false
    public var paused: [String] = []
    public var online = true
    /// Battery draw smoothed over the last couple of minutes, in watts.
    public var averageWatts = 0.0
    public var lastRun: EmergencyRecord?

    public init() {}
    public var claudeDetected: Bool { !processes.isEmpty || sessions.contains(where: \.busy) }
    public var busyAgents: [String] {
        Array(Set(sessions.filter(\.busy).map(\.agentName))).sorted()
    }
    /// Something can change without an event to say so: a hold to guard, a shut lid to check, or an
    /// agent that only its processes give away. Otherwise a hook or a slow tick is enough.
    public var needsCloseWatch: Bool {
        guarding || lidClosed || processes.contains { p in Agents.all.contains { $0.startsUnknown && $0.processNames.contains(p.name) } }
    }
}

/// Sleep control. There is no mode to switch on: every tick asks one question — should the Mac be
/// allowed to sleep right now — and holds or releases accordingly. An agent that is working (or a
/// manual override) holds sleep off; heat, a flat battery or simple inactivity let it go again.
/// Once the lid closes on battery everything gets throttled; on the charger Claude Code keeps full
/// speed. Either way the guards can force sleep outright.
public final class Guardian {
    public static let warnCelsius = 85.0
    public static let sleepCelsius = 95.0
    public static let lowPowerLabel = "Low Power Mode"

    public var notify: (Notice) -> Void = { _ in }
    /// Turn on by itself when Claude Code is working (the app sets this from Settings).
    public var autoStart = false
    /// Set by the long-running owner (the app, the terminal loop). A one-shot `status` must not touch sleep.
    public var ownsSleep = false
    public private(set) var snapshot = Snapshot()

    private var manageSleep = false
    /// Last moment an agent reported work. Sleep is held for `idleMinutes` past it, so the Mac does
    /// not drop out from under someone who is about to send the next prompt.
    private var lastBusy: Date?
    private var lidChanges = LidChanges()
    private var recovered = false
    private var peak = 0.0
    private var batteryStart = 0
    private var warnedHot = false
    private var warnedBattery = false
    private var notedLimitWait = false
    private let network = Connectivity()
    private var offlineSince: Date?
    private var lastRejoin: Date?
    private var lastLidSleep = Date.distantPast
    private var warnedSleepStuck = false
    private var usage = RunUsage()
    private var lastTick: Date?
    private var lastSample = Date.distantPast

    public init() { snapshot.lastRun = History.runs(1).first }

    /// Keep the Mac awake no matter what the agents report — for tools with no hook API.
    public func holdManually(for seconds: TimeInterval) {
        snapshot.manualUntil = Date().addingTimeInterval(seconds)
        log("manual hold on")
    }

    /// Skip the rest of the wait for the next prompt.
    public func endIdleWait() {
        lastBusy = nil
        log("idle wait ended by hand")
    }

    public func releaseManual() {
        if snapshot.manualUntil != nil { log("manual hold off") }
        snapshot.manualUntil = nil
    }

    /// The owner is going away: let go of everything, so no `disablesleep` outlives the process.
    public func shutdown() {
        releaseManual()
        autoStart = false
        tick()
        log("quit")
    }

    private func log(_ message: String) { if ownsSleep { Log.write(message) } }

    private func tell(_ notice: Notice) {
        // The log ends up in bug reports, and a hotspot is usually named after its owner.
        if case .rejoined = notice { log("notice: rejoined the saved network") } else { log("notice: \(notice)") }
        notify(notice)
    }

    @discardableResult
    public func tick() -> Snapshot {
        let now = Date()
        let before = snapshot
        let firstTick = lastTick == nil
        let elapsed = lastTick.map { now.timeIntervalSince($0) } ?? 0
        lastTick = now
        if ownsSleep, !recovered { recovered = true; recoverLidMode() }
        snapshot.soc = Thermal.socCelsius()
        snapshot.battery = Power.battery()
        snapshot.lidClosed = Power.lidClosed() && !Power.externalDisplayConnected()
        snapshot.processes = Processes.agentTree()
        Sessions.observe(processes: snapshot.processes)
        snapshot.sessions = Sessions.active()
        snapshot.online = network.isOnline

        if let until = snapshot.manualUntil, until <= now { snapshot.manualUntil = nil }
        if snapshot.sessions.contains(where: \.busy) { lastBusy = now }
        // Restarted (an update, a login) in the middle of the idle wait: carry on with it.
        if firstTick, lastBusy == nil { lastBusy = Sessions.lastReportedActivity(snapshot.sessions) }
        if !firstTick { account(elapsed, before: before) }

        let decision = Self.decide(snapshot, autoStart: autoStart, lastBusy: lastBusy, now: now,
                                   floor: Settings.batteryFloor, idleMinutes: Settings.idleMinutes)
        snapshot.holdReason = decision.reason
        snapshot.idleUntil = nil
        if case .hold = decision, snapshot.busyAgents.isEmpty, snapshot.manualUntil == nil {
            snapshot.idleUntil = lastBusy?.addingTimeInterval(Double(Settings.idleMinutes) * 60)
        }
        let wasGuarding = snapshot.guarding
        switch decision {
        case .hold: if !wasGuarding { startHold() }
        case .release: if wasGuarding { stopHold(reason: decision.reason) }
        case .danger:
            if wasGuarding {
                let record = stopHold(reason: decision.reason)
                if snapshot.lidClosed { forceSleep(record) }
            }
        }
        if snapshot.guarding { holdTick() } else if ownsSleep { letSleep() }
        if ownsSleep { sample(now, changed: wasGuarding != snapshot.guarding || before.battery?.onAC != snapshot.battery?.onAC) }
        return snapshot
    }

    enum Decision: Equatable {
        case hold(String), release(String)
        /// Too hot or too low: with the lid shut, sleep is forced, not just allowed.
        case danger(String)

        var reason: String {
            switch self { case .hold(let r), .release(let r), .danger(let r): return r }
        }
    }

    /// The whole policy, in one place.
    static func decide(_ s: Snapshot, autoStart: Bool, lastBusy: Date?, now: Date, floor: Int, idleMinutes: Int) -> Decision {
        if let b = s.battery, !b.charging, b.percent <= floor { return .danger("Battery reached \(b.percent)%") }
        if let soc = s.soc, soc >= sleepCelsius { return .danger("SoC reached \(Int(soc))°") }
        if let until = s.manualUntil, until > now { return .hold("kept awake by hand") }
        guard autoStart else { return .release("automatic hold is off") }
        if !s.busyAgents.isEmpty { return .hold(s.busyAgents.joined(separator: ", ") + " working") }
        // Nothing is working now: keep the Mac up a little longer in case the next prompt is coming.
        if let last = lastBusy {
            let left = Double(idleMinutes) * 60 - now.timeIntervalSince(last)
            if left > 0 { return .hold("waiting for the next prompt, \(duration(left + 59)) left") }
        }
        return .release(s.claudeDetected ? "no agent is working" : "no agent running")
    }

    /// Books the time since the last tick and logs what changed around us.
    private func account(_ elapsed: TimeInterval, before: Snapshot) {
        if let b = snapshot.battery, !b.onAC {
            let weight = before.averageWatts == 0 ? 1 : min(1, elapsed / 120)
            snapshot.averageWatts += (b.watts - snapshot.averageWatts) * weight
        } else {
            snapshot.averageWatts = 0
        }
        if snapshot.guarding {
            usage.add(elapsed, busy: snapshot.sessions.contains(where: \.busy), lidClosed: snapshot.lidClosed,
                      battery: snapshot.battery, previousPercent: before.battery?.percent)
        }
        if elapsed >= RunUsage.sleepGap {
            log("no ticks for \(Self.duration(elapsed)): the Mac slept\(before.guarding ? " DURING A HOLD" : "")")
        }
        if before.lidClosed != snapshot.lidClosed { log(snapshot.lidClosed ? "lid closed" : "lid open") }
        if before.busyAgents != snapshot.busyAgents {
            log(snapshot.busyAgents.isEmpty ? "agents idle" : snapshot.busyAgents.joined(separator: ", ") + " working")
        }
        if before.online != snapshot.online { log(snapshot.online ? "network back" : "network lost") }
        if let old = before.battery, let new = snapshot.battery, old.onAC != new.onAC {
            log("\(new.onAC ? "charger connected" : "on battery") at \(new.percent)%")
        }
    }

    /// Once a minute while holding, every five minutes otherwise, and whenever the line would bend.
    private func sample(_ now: Date, changed: Bool) {
        guard let b = snapshot.battery, changed || now.timeIntervalSince(lastSample) >= (snapshot.guarding ? 60 : 300)
        else { return }
        lastSample = now
        History.add(BatterySample(t: now, p: b.percent, w: (b.watts * 10).rounded() / 10, c: (snapshot.soc ?? 0).rounded(),
                                  ac: b.onAC, lid: snapshot.lidClosed, hold: snapshot.guarding))
    }

    private func startHold() {
        manageSleep = Power.hasSleepControl()
        peak = 0; warnedHot = false; warnedBattery = false; notedLimitWait = false
        offlineSince = nil; lastRejoin = nil
        usage = RunUsage()
        batteryStart = snapshot.battery?.percent ?? 0
        snapshot.guarding = true
        snapshot.startedAt = Date()
        Power.holdAwake()
        if manageSleep { Power.setSleepDisabled(true) }
        log("hold on: \(snapshot.holdReason), battery \(batteryStart)%, \(Int(snapshot.soc ?? 0))°"
            + (manageSleep ? "" : ", NO HELPER so the lid still sleeps the Mac"))
    }

    @discardableResult
    private func stopHold(reason: String) -> EmergencyRecord {
        let record = record(reason)
        if ownsSleep { History.add(record) }
        snapshot.lastRun = record
        log("hold off: \(reason), \(record.summary)")
        leaveLidMode()
        if manageSleep { Power.setSleepDisabled(false) }
        Power.releaseAwake()
        snapshot.guarding = false
        snapshot.startedAt = nil
        return record
    }

    /// Not holding: make sure nothing still keeps the Mac up that should not. macOS decides lid sleep
    /// only at the moment the lid shuts; if we were holding then, nothing re-checks once we let go,
    /// and a Mac in a bag stays awake until the battery is flat. So a closed lid gets put to sleep here.
    private func letSleep() {
        releaseSleepDisabled()
        guard snapshot.lidClosed || onlyClaudeAppKeepsAwake(),
              Date().timeIntervalSince(lastLidSleep) > 60 else { return }
        lastLidSleep = Date()
        log("sleeping the Mac: \(snapshot.lidClosed ? "lid closed and nothing to hold for" : "only the Claude app was keeping it up")")
        Power.sleepNow()
    }

    /// A `disablesleep` left on blocks every kind of sleep, `sleepnow` included, and survives a restart.
    /// Only the helper can turn it off; when the helper is gone, say so instead of failing quietly.
    private func releaseSleepDisabled() {
        guard Power.sleepDisabled() else { warnedSleepStuck = false; return }
        if Power.hasSleepControl() { Power.setSleepDisabled(false); return }
        if !warnedSleepStuck { warnedSleepStuck = true; tell(.sleepStuck) }
    }

    /// Lid open: the Claude app holds idle sleep off for as long as it runs, even with nothing to do.
    /// Once it is the only thing left in the way (the display already off, nothing else playing or
    /// busy), sleep as macOS would have, unless its sleep timer says never.
    private func onlyClaudeAppKeepsAwake() -> Bool {
        Power.idleSleepBlockers() == ["Claude"] && Power.idleSleepMinutes() > 0
    }

    private func holdTick() {
        // The helper may get approved while a hold is already running.
        if !manageSleep, Power.hasSleepControl() { manageSleep = true; Power.setSleepDisabled(true) }
        let soc = snapshot.soc ?? 0
        peak = max(peak, soc)

        let waiting = snapshot.sessions.contains(where: \.waiting)
        if waiting, !notedLimitWait { notedLimitWait = true; tell(.limitWait) }
        if !waiting { notedLimitWait = false }

        if soc >= Self.warnCelsius, !warnedHot { warnedHot = true; tell(.warm(soc)) }
        if soc < Self.warnCelsius - 5 { warnedHot = false }
        if let b = snapshot.battery, !b.charging, b.percent <= Settings.batteryFloor + 5, !warnedBattery {
            warnedBattery = true; tell(.batteryLow(b.percent))
        }

        rejoinTick()

        let onPower = snapshot.battery?.onAC ?? true
        if snapshot.lidClosed && !onPower { enterLidMode() } else { leaveLidMode() }
    }

    /// Off the network with a hotspot saved: join it again. macOS gets a grace period to do it
    /// itself first, and a failed attempt is not repeated for a minute.
    private func rejoinTick() {
        let ssid = Settings.rejoinSSID
        guard !ssid.isEmpty else { return }
        guard !snapshot.online else {
            offlineSince = nil
            // Only ours to report: coming back on the home Wi-Fi by itself is not a rejoin.
            if lastRejoin != nil { lastRejoin = nil; tell(.rejoined(ssid)) }
            return
        }
        let now = Date()
        let since = offlineSince ?? now
        offlineSince = since
        guard now.timeIntervalSince(since) >= 15 else { return }
        guard now.timeIntervalSince(lastRejoin ?? .distantPast) >= 60 else { return }
        lastRejoin = now
        log("offline, trying to rejoin the saved network")
        WiFi.join(ssid)
    }

    private func record(_ reason: String) -> EmergencyRecord {
        EmergencyRecord(reason: reason, peakCelsius: peak, startedAt: snapshot.startedAt ?? Date(), endedAt: Date(),
                        batteryStart: batteryStart, batteryEnd: snapshot.battery?.percent ?? 0,
                        sessions: snapshot.sessions, usage: usage).withoutPrompts()
    }

    /// Heat or a flat battery with the lid shut: save the session and put the Mac to sleep for real.
    private func forceSleep(_ record: EmergencyRecord) {
        record.save()
        snapshot.manualUntil = nil
        tell(.emergency(record.reason))
        lastLidSleep = Date()
        Power.sleepNow()
    }

    private func enterLidMode() {
        let pids = Set(snapshot.processes.map(\.pid))
        if !snapshot.lidMode {
            snapshot.lidMode = true
            lidChanges.lowPower = manageSleep && !Power.lowPowerMode()
            lidChanges.timeMachine = manageSleep && Power.timeMachineAutoBackup()
            lidChanges.save()
            if lidChanges.lowPower { Power.setLowPowerMode(true) }
            if lidChanges.timeMachine { Power.setTimeMachine(enabled: false) }
            snapshot.paused = Processes.setPaused(true)
                + (lidChanges.timeMachine ? ["Time Machine"] : []) + (lidChanges.lowPower ? [Self.lowPowerLabel] : [])
            log("throttling \(pids.count) processes; changed: \(snapshot.paused.joined(separator: ", "))")
        }
        let fresh = pids.subtracting(lidChanges.throttled)
        guard !fresh.isEmpty else { return }
        lidChanges.throttled.formUnion(fresh)
        lidChanges.save()
        Processes.setBackground(fresh, true)
    }

    private func leaveLidMode() {
        guard snapshot.lidMode else { return }
        snapshot.lidMode = false
        snapshot.paused = []
        undoLidChanges()
        log("back to full speed")
    }

    /// A run that crashed or was killed in lid mode left its changes behind; take them back now.
    private func recoverLidMode() {
        guard let left = LidChanges.load() else { return }
        snapshot.processes = Processes.agentTree()
        lidChanges = left
        log("the last run ended without cleaning up; undoing its lid-closed changes")
        undoLidChanges()
    }

    private func undoLidChanges() {
        Processes.setBackground(lidChanges.throttled.intersection(snapshot.processes.map(\.pid)), false)
        _ = Processes.setPaused(false)
        if lidChanges.lowPower { Power.setLowPowerMode(false) }
        if lidChanges.timeMachine { Power.setTimeMachine(enabled: true) }
        lidChanges = LidChanges()
        LidChanges.clear()
    }

    public static func duration(_ seconds: TimeInterval) -> String {
        let m = Int(seconds) / 60
        return m >= 60 ? "\(m / 60)h \(String(format: "%02d", m % 60))m" : "\(m)m"
    }
}

/// What lid mode switched itself, so leaving it never undoes a choice the user made.
/// Kept on disk while the mode is on, so a run that dies in it can be cleaned up at the next launch.
private struct LidChanges: Codable {
    var lowPower = false
    var timeMachine = false
    var throttled = Set<Int32>()

    private static let file = AppDir.url.appendingPathComponent("lid-mode.json")

    func save() {
        if let data = try? JSONEncoder().encode(self) { try? data.write(to: Self.file, options: .atomic) }
    }

    static func load() -> LidChanges? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(LidChanges.self, from: $0) }
    }

    static func clear() { try? FileManager.default.removeItem(at: file) }
}
