import AppKit
import Combine
import ServiceManagement
import SwiftUI
import LidlezzCore

@MainActor
final class Model: ObservableObject {
    /// What the panel shows. Only kept up to date while it is open; `latest` always is.
    @Published var snap = Snapshot()
    private var latest = Snapshot()
    /// The temperature next to the menu bar icon; empty while the Mac may sleep.
    @Published private(set) var menuTitle = ""
    @Published var tab = PanelTab.now
    @Published private(set) var samples: [BatterySample] = []
    @Published private(set) var runs: [EmergencyRecord] = []
    /// A short confirmation in the footer.
    @Published private(set) var toast: String?
    private var panelOpen = false
    private var lastRefresh = Date.distantPast
    private var sessionWatcher: DispatchSourceFileSystemObject?
    @Published var batteryFloor = Settings.batteryFloor { didSet { Settings.batteryFloor = batteryFloor } }
    @Published var idleMinutes = Settings.idleMinutes { didSet { Settings.idleMinutes = idleMinutes } }
    @Published var rejoinSSID = Settings.rejoinSSID { didSet { Settings.rejoinSSID = rejoinSSID } }
    @Published var autoStart = Settings.autoStart {
        didSet { Settings.autoStart = autoStart; queue.async { self.guardian.autoStart = self.autoStart } }
    }
    @Published var openAtLogin = Settings.openAtLogin {
        didSet { Settings.openAtLogin = openAtLogin; applyOpenAtLogin() }
    }
    @Published var emergency = EmergencyRecord.load()
    @Published var helper = Helper.State.notInstalled
    @Published private var helperChecked = false
    @Published var agents: [(agent: Agent, wired: Bool)] = []
    @Published var notificationsAllowed = false
    /// Saved hotspots the Mac can rejoin without asking for a password.
    @Published var hotspots: [String] = []

    private let guardian = Guardian()
    private let queue = DispatchQueue(label: "lidlezz.guardian")
    private let notifier = Notifier()
    private let onboarding = PanelWindow()
    private let report = PanelWindow()
    private lazy var updater: Updater = {
        let u = Updater(notifier: notifier)
        u.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        return u
    }()
    private var bag = Set<AnyCancellable>()

    init() {
        guardian.autoStart = autoStart
        #if DEBUG
        if Preview.isOn { Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.refresh() }; return }
        #endif
        guardian.ownsSleep = true
        queue.async { History.tidy(); Log.write("started \(Report.version)") }
        guardian.notify = { [weak self] notice in
            DispatchQueue.main.async { self?.handle(notice) }
        }
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.refreshIfDue() }
        watchSessions()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil,
                                                          queue: .main) { [weak self] _ in self?.checkEmergency() }
        applyOpenAtLogin()
        refresh()
        checkPermissions()
        if !Settings.onboarded { showOnboarding() }
        checkEmergency()
        checkForUpdate()
        loadNetworks()
        Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in self?.checkForUpdate() }
    }

    // MARK: updates

    var canSelfUpdate: Bool { updater.canSelfUpdate }

    var versionText: String {
        #if DEBUG
        if Preview.isStaged { return "" }
        #endif
        return Report.version
    }

    var updateAvailable: String? { updater.available?.version }

    func checkForUpdateNow() { updater.checkNow() }

    func copyBrewCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Install.brewUpgradeCommand, forType: .string)
        say("Command copied")
    }

    private func checkForUpdate() {
        updater.check()
    }

    // MARK: guarding

    var headline: String {
        if !snap.guarding { return "Your Mac can sleep" }
        if manualHold { return "Kept awake by hand" }
        return snap.idleUntil == nil ? "Staying awake" : "Waiting for your next prompt"
    }

    var subline: String {
        if manualHold, snap.guarding { return "\(manualLeft) left" }
        let reason = snap.idleUntil != nil ? "No agent is working"
            : snap.busyAgents.count > 1 ? "\(snap.busyAgents.count) agents working" : snap.holdReason
        let text = reason.prefix(1).uppercased() + reason.dropFirst()
        return snap.guarding ? "\(text) · \(runningFor)" : text
    }

    var stateColor: Color {
        !snap.guarding ? .secondary.opacity(0.5) : snap.idleUntil == nil ? Theme.green : .accentColor
    }

    private var runningFor: String { snap.startedAt.map { Guardian.duration(Date().timeIntervalSince($0)) } ?? "" }

    /// Without the helper everything looks fine until the lid closes, so say it up front.
    var helperProblem: String? {
        #if DEBUG
        if Preview.isStaged { return nil }
        #endif
        guard helperChecked else { return nil }
        switch helper {
        case .ready: return nil
        case .needsApproval: return "Closing the lid still sleeps your Mac. Allow Lidlezz in System Settings."
        case .notInstalled: return "Closing the lid still sleeps your Mac. Sleep control isn't set up."
        case .installedButUnreachable: return "Sleep control isn't answering. Closing the lid may sleep your Mac."
        }
    }

    /// The panel's manual override: keep the Mac awake for a while whatever the agents report.
    static let manualHours = 2.0

    var manualHold: Bool { snap.manualUntil != nil }

    var manualLeft: String {
        snap.manualUntil.map { Guardian.duration($0.timeIntervalSinceNow) } ?? ""
    }

    func setManualHold(_ on: Bool) {
        queue.async {
            on ? self.guardian.holdManually(for: Self.manualHours * 3600) : self.guardian.releaseManual()
            _ = self.guardian.tick()
        }
        refresh()
    }

    func endIdleWait() {
        queue.async { self.guardian.endIdleWait() }
        refresh()
    }

    /// Re-read them, so a hotspot joined by hand a minute ago is offered here.
    func loadNetworks() {
        DispatchQueue.global().async {
            let found = WiFi.savedHotspots()
            DispatchQueue.main.async {
                let picked = self.rejoinSSID
                self.hotspots = picked.isEmpty || found.contains(picked) ? found : [picked] + found
            }
        }
    }

    func refresh() {
        queue.async {
            var s = self.guardian.tick()
            #if DEBUG
            if Preview.isOn { Preview.stage(&s) }
            #endif
            DispatchQueue.main.async {
                self.lastRefresh = Date()
                let heldBefore = self.latest.guarding
                self.latest = s
                let title = s.guarding ? s.soc.map { String(format: "%.0f°", $0) } ?? "–" : ""
                if title != self.menuTitle { self.menuTitle = title }
                if self.panelOpen {
                    self.snap = s
                    if s.guarding != heldBefore { self.loadHistory() }
                }
            }
        }
    }

    /// Every three seconds while there is something to watch, every fifteen otherwise. A hook event
    /// does not wait for either.
    private func refreshIfDue() {
        if panelOpen || latest.needsCloseWatch || Date().timeIntervalSince(lastRefresh) >= 15 { refresh() }
    }

    /// The hooks write session files, so a change in their folder means an agent said something.
    /// While sleep is already held the regular tick is soon enough.
    private func watchSessions() {
        let fd = open(Sessions.dir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in
            guard let self, !self.latest.guarding else { return }
            self.refresh()
        }
        source.setCancelHandler { Darwin.close(fd) }
        source.resume()
        sessionWatcher = source
    }

    func panelDidOpen() {
        panelOpen = true
        snap = latest
        refresh()
        checkPermissions()
        loadHistory()
    }

    func panelDidClose() { panelOpen = false }

    // MARK: history and diagnostics

    func loadHistory() {
        DispatchQueue.global(qos: .userInitiated).async {
            let samples = History.samples(since: Date().addingTimeInterval(-86400))
            let runs = History.runs(200)
            DispatchQueue.main.async { (self.samples, self.runs) = (samples, runs) }
        }
    }

    func copyReport() {
        DispatchQueue.global(qos: .userInitiated).async {
            let text = Report.text()
            DispatchQueue.main.async {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                self.say("Report copied")
            }
        }
    }

    func showLog() { NSWorkspace.shared.activateFileViewerSelecting([Log.file]) }

    private func say(_ text: String) {
        toast = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if self.toast == text { self.toast = nil } }
    }

    private func handle(_ notice: Notice) {
        notifier.post(notice)
        if case .emergency = notice { checkEmergency() }
        if case .sleepStuck = notice { showOnboarding() }
        refresh()
    }

    private func applyOpenAtLogin() {
        if openAtLogin { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
    }

    // MARK: windows

    func showOnboarding() {
        checkPermissions()
        onboarding.show(title: "Lidlezz", width: 480) { OnboardingView().environmentObject(self) }
    }

    func finishOnboarding() {
        Settings.onboarded = true
        onboarding.close()
    }

    private func checkEmergency() {
        emergency = EmergencyRecord.load()
        guard emergency != nil else { return }
        report.show(title: "Lidlezz", width: 360) { FallbackView().environmentObject(self) }
    }

    func dismissEmergency() {
        EmergencyRecord.clear()
        emergency = nil
        report.close()
    }

    func resumeInTerminal() {
        guard let cmd = emergency?.resumeInDirectoryCommand else { return }
        let escaped = cmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let script = "tell application \"Terminal\"\nactivate\ndo script \"\(escaped)\"\nend tell"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        try? p.run()
        dismissEmergency()
    }

    // MARK: setup steps

    private var cliPath: String {
        Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("lidlezz").path
    }

    func checkPermissions() {
        DispatchQueue.global().async {
            let state = Helper.state()
            DispatchQueue.main.async { self.helper = state; self.helperChecked = true }
        }
        agents = Agents.present().map { ($0, Agents.isWired($0)) }
        notifier.isAllowed { self.notificationsAllowed = $0 }
    }

    func installHelper() {
        DispatchQueue.global().async {
            let state = Helper.install()
            DispatchQueue.main.async { self.helper = state }
        }
    }

    var hooksInstalled: Bool {
        let wirable = agents.filter { $0.agent.canReportActivity }
        return !wirable.isEmpty && wirable.allSatisfy(\.wired)
    }

    func installHooks() {
        for entry in agents where entry.agent.canReportActivity && !entry.wired {
            Agents.wire(entry.agent, executable: cliPath)
        }
        checkPermissions()
    }

    func wire(_ agent: Agent) {
        Agents.wire(agent, executable: cliPath)
        checkPermissions()
    }

    func allowNotifications() { notifier.requestPermission { self.notificationsAllowed = $0 } }

    /// Runs on every way out (Quit, logout, an update, `brew uninstall`), not only the Quit button.
    func shutdown() { queue.sync { guardian.shutdown() } }
}
