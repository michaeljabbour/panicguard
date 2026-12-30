import Darwin
import Foundation

/// What the Workload page asks macOS. Nothing here runs unless someone has that page open, and the arguments of a command are looked through and let go.
public enum Machine {
    private static let runs: Set<String> = ["node", "python", "python3", "Python", "npm", "npx", "uv", "uvx", "bun", "deno", "docker"]
    public static func running(_ all: ProcessTable) -> [Running] {
        all.values.map { p in
            let n = Processes.name(p.path), file = (p.path as NSString).lastPathComponent, look = p.uid == getuid() && (runs.contains(file) || file.hasPrefix("python") || file.lowercased().contains("mcp"))
            return Running(pid: p.pid, ppid: p.ppid, name: n, bytes: p.memory, start: p.start, args: look ? arguments(p.pid) : [])
        }
    }
    /// The words a program was started with. What follows them is its environment, which is never read.
    static func arguments(_ pid: Int32) -> [String] {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var buf = [UInt8](repeating: 0, count: size); guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0, size > 4 else { return [] }
        let count = Int(buf.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }); var i = 4, out: [String] = []
        while i < size, buf[i] != 0 { i += 1 }; while i < size, buf[i] == 0 { i += 1 }        // the program's path, and the gap after it
        while out.count < min(count, 40), i < size { let from = i; while i < size, buf[i] != 0 { i += 1 }; out.append(String(decoding: buf[from..<i], as: UTF8.self)); i += 1 }
        return out
    }
    /// The folder a program works in.
    public static func folder(_ pid: Int32) -> String? {
        var v = proc_vnodepathinfo(); let n = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &v, n) == n else { return nil }
        let s = withUnsafeBytes(of: &v.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }; return s.isEmpty ? nil : s
    }
    public static func ports() -> [OpenPort] { OpenPort.parse(Processes.run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-F", "pcn"])) }
    /// How much each folder holds on the disk. It can take a minute, so it only runs when someone asks.
    public static func measure(_ places: [DiskPlaces.Place]) -> [DiskPlace] {
        places.compactMap { p in Processes.run("/usr/bin/du", ["-skx", p.path]).split(whereSeparator: { $0 == "\t" || $0 == " " }).first.flatMap { Int($0) }.map { DiskPlace(name: p.name, kind: p.kind, mb: $0 / 1024) } }
    }
}
