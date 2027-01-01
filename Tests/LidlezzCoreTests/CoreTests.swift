import XCTest
@testable import LidlezzCore

final class CoreTests: XCTestCase {
    private let now = Date()

    /// Every path the code touches moves to a scratch directory, never the real one.
    override class func setUp() {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("lidlezz-tests-\(UUID().uuidString)")
        setenv("LIDLEZZ_HOME", home.path, 1)
    }

    private func battery(_ percent: Int, onAC: Bool = false) -> Battery {
        Battery(percent: percent, charging: onAC, onAC: onAC, watts: onAC ? 0 : 6, fullWattHours: 50)
    }

    private func session(busy: Bool, prompt: String = "secret") -> Session {
        Session(id: "claude:abc", agent: "claude", cwd: "/tmp/x", prompt: prompt, toolCalls: 1,
                working: busy, waiting: false, updatedAt: now)
    }

    private func decide(_ s: Snapshot, lastBusy: Date? = nil, autoStart: Bool = true, idle: Int = 120) -> Guardian.Decision {
        Guardian.decide(s, autoStart: autoStart, lastBusy: lastBusy, now: now, floor: 15, idleMinutes: idle)
    }

    func testIdleWaitLastsTwoHours() {
        var s = Snapshot(); s.battery = battery(80); s.soc = 50
        XCTAssertEqual(decide(s, lastBusy: now.addingTimeInterval(-60)), .hold("waiting for the next prompt, 1h 59m left"))
        guard case .hold = decide(s, lastBusy: now.addingTimeInterval(-119 * 60)) else { return XCTFail("let go early") }
        guard case .release = decide(s, lastBusy: now.addingTimeInterval(-121 * 60)) else { return XCTFail("held too long") }
        guard case .release = decide(s, lastBusy: now.addingTimeInterval(-60), autoStart: false) else { return XCTFail() }
    }

    func testGuardsBeatEverything() {
        var s = Snapshot(); s.sessions = [session(busy: true)]; s.manualUntil = now.addingTimeInterval(600)
        s.soc = 50; s.battery = battery(15)
        XCTAssertEqual(decide(s, lastBusy: now), .danger("Battery reached 15%"))
        s.battery = battery(15, onAC: true)
        guard case .hold = decide(s) else { return XCTFail("charging is not danger") }
        s.battery = battery(80); s.soc = 95
        XCTAssertEqual(decide(s, lastBusy: now), .danger("SoC reached 95°"))
    }

    func testUsageAddsUp() {
        var u = RunUsage()
        for i in 0..<400 { u.add(3, busy: i < 100, lidClosed: true, battery: battery(80 - i / 100), previousPercent: 80 - max(0, i - 1) / 100) }
        XCTAssertEqual(u.worked, 300); XCTAssertEqual(u.lidClosed, 1200); XCTAssertEqual(u.drained, 3)
        XCTAssertEqual(u.drainPerHour!, 9, accuracy: 0.01)
        u.add(3600, busy: true, lidClosed: true, battery: battery(70), previousPercent: 77)
        XCTAssertEqual(u.slept, 3600); XCTAssertEqual(u.worked, 300, "sleep is not work")
        XCTAssertEqual(u.drained, 10)
    }

    func testHoursLeft() {
        XCTAssertEqual(battery(65).hoursLeft(to: 15, drawing: 5)!, 5, accuracy: 0.01)
        XCTAssertNil(battery(65, onAC: true).hoursLeft(to: 15, drawing: 5))
        XCTAssertNil(battery(15).hoursLeft(to: 15, drawing: 5))
    }

    /// A v0.3.3 line: dates as seconds since 2001, prompts kept, no usage.
    func testOldRunsAreReadAndCleaned() throws {
        let old = #"{"startedAt":820435434.5,"reason":"no agent is working","peakCelsius":55.8,"sessions":[{"waiting":false,"updatedAt":820435842.3,"cwd":"/x","id":"claude:abc","agent":"claude","toolCalls":21,"prompt":"my secret","working":false}],"batteryStart":100,"endedAt":820437579.5,"batteryEnd":88}"#
        let file = AppDir.url.appendingPathComponent("runs.jsonl")
        try Data((old + "\nnot json\n").utf8).write(to: file)
        History.tidy()
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(text.contains("my secret"))
        XCTAssertTrue(text.contains("not json"), "a line we cannot read is not ours to drop")
        let run = try XCTUnwrap(History.runs(5).first)
        XCTAssertEqual(run.startedAt.timeIntervalSinceReferenceDate, 820435434, accuracy: 1)
        XCTAssertEqual(run.batterySpent, 12)
        XCTAssertEqual(run.resumeCommand, "claude --resume 'abc'")
    }

    func testSamplesRoundTripAndExpire() {
        for age in [20.0, 1, 0] {
            History.add(BatterySample(t: now.addingTimeInterval(-age * 86400), p: 50, w: 5, c: 60, ac: false, lid: true, hold: true))
        }
        History.tidy()
        XCTAssertEqual(History.samples(since: .distantPast).count, 2)
    }

    func testIdleSettingIsClamped() {
        Settings.idleMinutes = 120; XCTAssertEqual(Settings.idleMinutes, 120)
        Settings.idleMinutes = 999; XCTAssertEqual(Settings.idleMinutes, 120)
        Settings.idleMinutes = 10
    }

    /// The kernel listing has to agree with `ps`, which is what it replaced.
    func testProcessListFindsThisProcess() throws {
        let me = try XCTUnwrap(Processes.snapshot().first { $0.pid == getpid() })
        XCTAssertEqual(me.ppid, getppid())
        XCTAssertEqual(me.name, (CommandLine.arguments[0] as NSString).lastPathComponent)
    }

    func testTemperatureIsReadAgainAndAgain() throws {
        let first = try XCTUnwrap(Thermal.socCelsius())
        let start = Date()
        for _ in 0..<20 { _ = Thermal.socCelsius() }
        print("socCelsius", Date().timeIntervalSince(start) * 50, "ms")
        let hottest = Thermal.sensors().filter { $0.name.contains("tdie") || $0.name.contains("ACC MTR") }.map(\.celsius).max()
        XCTAssertEqual(try XCTUnwrap(Thermal.socCelsius()), hottest ?? first, accuracy: 15)
    }

    func testLogRotates() {
        for i in 0..<9000 { Log.write(String(repeating: "x", count: 80) + "\(i)") }
        XCTAssertTrue(Log.tail(1)[0].hasSuffix("8999"))
        let size = (try? FileManager.default.attributesOfItem(atPath: Log.file.path)[.size] as? Int) ?? 0
        XCTAssertLessThan(size, 600_000)
    }
}
