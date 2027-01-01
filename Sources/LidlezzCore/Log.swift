import Foundation

/// What Lidlezz did and why, one plain line per event, for the day something went wrong in a bag.
/// Only the process that owns sleep writes here. Two files of half a megabyte at most.
public enum Log {
    public static let file = AppDir.url.appendingPathComponent("lidlezz.log")
    private static let older = AppDir.url.appendingPathComponent("lidlezz.old.log")
    private static let limit: UInt64 = 512 * 1024
    private static let lock = NSLock()
    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    public static func write(_ message: String) {
        lock.lock(); defer { lock.unlock() }
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? UInt64) ?? 0
        if size > limit {
            try? FileManager.default.removeItem(at: older)
            try? FileManager.default.moveItem(at: file, to: older)
        }
        Lines.append(Data("\(stamp.string(from: Date()))  \(message)".utf8), to: file)
    }

    public static func tail(_ count: Int) -> [String] {
        let all = [older, file].flatMap { Lines.read($0) }.map { String(decoding: $0, as: UTF8.self) }
        return Array(all.suffix(count))
    }
}

/// Append-only files with one record per line.
enum Lines {
    static func append(_ line: Data, to url: URL) {
        let data = line + [0x0A]
        guard let handle = try? FileHandle(forWritingTo: url) else {
            try? data.write(to: url)
            return
        }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
    }

    static func read(_ url: URL) -> [Data] {
        ((try? Data(contentsOf: url)) ?? Data()).split(separator: 0x0A).map { Data($0) }
    }

    static func replace(_ url: URL, with lines: [Data]) {
        try? Data(lines.flatMap { $0 + [0x0A] }).write(to: url, options: .atomic)
    }
}
