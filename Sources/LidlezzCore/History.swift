import Foundation

/// The battery at one moment. Short keys: there is one of these a minute.
public struct BatterySample: Codable, Identifiable {
    public let t: Date
    /// Percent, watts drawn (0 on the charger), SoC temperature.
    public let p: Int
    public let w: Double
    public let c: Double
    public let ac: Bool
    public let lid: Bool
    /// Sleep was being held off.
    public let hold: Bool
    public var id: Date { t }

    public init(t: Date, p: Int, w: Double, c: Double, ac: Bool, lid: Bool, hold: Bool) {
        (self.t, self.p, self.w, self.c, self.ac, self.lid, self.hold) = (t, p, w, c, ac, lid, hold)
    }
}

/// Battery samples and finished runs. macOS drops its own power logs within a week.
public enum History {
    private static let batteryFile = AppDir.url.appendingPathComponent("battery.jsonl")
    private static let runsFile = AppDir.url.appendingPathComponent("runs.jsonl")
    private static let sampleLife: TimeInterval = 14 * 86400

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return e
    }()

    /// Dates were written as seconds since 2001 up to v0.3.3; both forms are read.
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        let iso = ISO8601DateFormatter()
        d.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer()
            if let seconds = try? value.decode(Double.self) { return Date(timeIntervalSinceReferenceDate: seconds) }
            let text = try value.decode(String.self)
            guard let date = iso.date(from: text) else {
                throw DecodingError.dataCorruptedError(in: value, debugDescription: "not a date: \(text)")
            }
            return date
        }
        return d
    }()

    public static func add(_ sample: BatterySample) { append(sample, to: batteryFile) }
    public static func add(_ run: EmergencyRecord) { append(run, to: runsFile) }

    private static func append<T: Encodable>(_ value: T, to url: URL) {
        if let line = try? encoder.encode(value) { Lines.append(line, to: url) }
    }

    public static func samples(since: Date) -> [BatterySample] {
        Lines.read(batteryFile).compactMap { try? decoder.decode(BatterySample.self, from: $0) }.filter { $0.t >= since }
    }

    /// Newest first.
    public static func runs(_ count: Int) -> [EmergencyRecord] {
        Lines.read(runsFile).suffix(count).reversed().compactMap { try? decoder.decode(EmergencyRecord.self, from: $0) }
    }

    /// Once per launch: old samples go, and so do the prompts that versions up to 0.3.3 kept in
    /// every run. A prompt is only there to label a live session; it has no business in a history.
    public static func tidy() {
        let samples = Lines.read(batteryFile)
        let cutoff = Date().addingTimeInterval(-sampleLife)
        let fresh = samples.filter { ((try? decoder.decode(BatterySample.self, from: $0))?.t ?? .distantPast) >= cutoff }
        if fresh.count < samples.count { Lines.replace(batteryFile, with: fresh) }

        var changed = false
        let runs = Lines.read(runsFile).map { line -> Data in
            guard let run = try? decoder.decode(EmergencyRecord.self, from: line),
                  run.sessions.contains(where: { !$0.prompt.isEmpty }),
                  let clean = try? encoder.encode(run.withoutPrompts()) else { return line }
            changed = true
            return clean
        }
        if changed { Lines.replace(runsFile, with: runs) }
        // Up to v0.3.3: a copy of the newest line in runs.jsonl, prompt included.
        try? FileManager.default.removeItem(at: AppDir.url.appendingPathComponent("last-run.json"))
    }
}
