import Darwin
import Foundation

public struct ProcessEntry: Identifiable, Hashable {
    public let pid: Int32
    public let ppid: Int32
    public let name: String
    public var id: Int32 { pid }
}

/// Agent processes and their children; background QoS; pausing heavy daemons.
public enum Processes {
    /// Every process, straight from the kernel: this runs on every tick, and launching `ps` each time
    /// cost more than everything else Lidlezz does.
    static func snapshot() -> [ProcessEntry] {
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0 else { return [] }
        let stride = MemoryLayout<kinfo_proc>.stride
        // Room for processes that start between the two calls.
        var list = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 64)
        size = list.count * stride
        guard sysctl(&mib, 3, &list, &size, nil, 0) == 0 else { return [] }
        var buffer = [CChar](repeating: 0, count: Int(ARG_MAX))
        return list.prefix(size / stride).map { info in
            let pid = info.kp_proc.p_pid
            return ProcessEntry(pid: pid, ppid: info.kp_eproc.e_ppid,
                                name: launchName(pid, &buffer) ?? shortName(info))
        }
    }

    /// The last path component of argv[0]. The kernel's own short name will not do: Claude Code's
    /// binary is named after its version. Nil for other users' processes, which hide their arguments.
    private static func launchName(_ pid: Int32, _ buffer: inout [CChar]) -> String? {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = buffer.count - 1
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return nil }
        buffer[size] = 0
        // Layout: argc, the executable's path, padding zeros, argv[0], …
        var i = 4
        while i < size, buffer[i] != 0 { i += 1 }
        while i < size, buffer[i] == 0 { i += 1 }
        guard i < size else { return nil }
        let argv0 = buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress! + i) }
        // A process that renames itself pads its title with spaces; a login shell starts with "-".
        return argv0.split(separator: "/").last?.trimmingCharacters(in: .whitespaces)
    }

    private static func shortName(_ info: kinfo_proc) -> String {
        withUnsafeBytes(of: info.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    /// Every known agent process followed by its descendants.
    public static func agentTree() -> [ProcessEntry] {
        let all = snapshot()
        var children: [Int32: [ProcessEntry]] = [:]
        for e in all { children[e.ppid, default: []].append(e) }
        var seen = Set<Int32>()
        var result: [ProcessEntry] = []
        let names = Agents.throttleNames
        var queue = all.filter { names.contains($0.name) }
        while !queue.isEmpty {
            let e = queue.removeFirst()
            guard seen.insert(e.pid).inserted else { continue }
            result.append(e)
            queue.append(contentsOf: children[e.pid] ?? [])
        }
        return result
    }

    /// Where a process is working.
    static func workingDirectory(of pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        return withUnsafeBytes(of: &info.pvi_cdir.vip_path) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
    }

    public static func setBackground(_ pids: Set<Int32>, _ on: Bool) {
        for pid in pids { Shell.run("/usr/sbin/taskpolicy", [on ? "-b" : "-B", "-p", String(pid)]) }
    }

    /// User-level daemons that burn CPU for nothing while the lid is closed.
    public static let pausable: [(label: String, process: String)] = [
        ("Photos analysis", "photoanalysisd"),
        ("Media analysis", "mediaanalysisd"),
    ]

    public static func setPaused(_ paused: Bool) -> [String] {
        let all = snapshot()
        return pausable.compactMap { item in
            let pids = all.filter { $0.name == item.process }.map(\.pid)
            guard !pids.isEmpty else { return nil }
            for pid in pids { kill(pid, paused ? SIGSTOP : SIGCONT) }
            return item.label
        }
    }
}
