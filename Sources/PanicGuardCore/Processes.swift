import Darwin
import Foundation

public struct Proc: Equatable, Sendable {
    public var pid, ppid: Int32
    public var uid: UInt32
    public var path: String
    public var memory: UInt64
    public var cpu: Double             // percent of one core
    public init(pid: Int32, ppid: Int32, uid: UInt32, path: String, memory: UInt64 = 0, cpu: Double = 0) {
        self.pid = pid; self.ppid = ppid; self.uid = uid; self.path = path; self.memory = memory; self.cpu = cpu
    }
}
public typealias ProcessTable = [Int32: Proc]

/// What a person would call the thing using up their Mac.
public struct Usage: Equatable, Sendable {
    public var name: String
    public var bundlePath: String?
    public var memory: UInt64 = 0
    public var cpu: Double = 0
    public init(name: String, bundlePath: String?, memory: UInt64 = 0, cpu: Double = 0) {
        self.name = name; self.bundlePath = bundlePath; self.memory = memory; self.cpu = cpu
    }
}

/// Something that could be paused as a unit: a whole app, or one command-line program.
public struct Candidate: Equatable, Sendable {
    public var name: String
    public var bundlePath: String?
    public var pids: [Int32]
    public var mainPid: Int32
    public var memory: UInt64
    public var startedBy: String?
}

public enum Processes {
    /// `cpu: true` also runs `ps`, the only unprivileged way to see other users' CPU use.
    /// The critical path uses `cpu: false`, because launching a program can fail when memory is gone.
    public static func snapshot(cpu: Bool) -> ProcessTable {
        var pids = [Int32](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 128)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        guard n > 0 else { return [:] }
        var out: ProcessTable = [:]
        var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        for pid in pids.prefix(Int(n)) where pid > 0 {
            var b = proc_bsdshortinfo(); let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &b, size) == size,
                  proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { continue }
            out[pid] = Proc(pid: pid, ppid: Int32(b.pbsi_ppid), uid: b.pbsi_uid, path: String(cString: buf), memory: footprint(pid))
        }
        if cpu { addPS(&out) }
        return out
    }

    static func footprint(_ pid: Int32) -> UInt64 {
        var r = rusage_info_v4()
        let ok = withUnsafeMutablePointer(to: &r) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return ok == 0 ? r.ri_phys_footprint : 0
    }

    private static func addPS(_ t: inout ProcessTable) {
        for line in run("/bin/ps", ["-Axo", "pid=,pcpu=,rss="]).split(separator: "\n") {
            let f = line.split(separator: " ", omittingEmptySubsequences: true)
            guard f.count == 3, let pid = Int32(f[0]), t[pid] != nil else { continue }
            t[pid]!.cpu = Double(f[1]) ?? 0
            if t[pid]!.memory == 0 { t[pid]!.memory = (UInt64(f[2]) ?? 0) * 1024 }
        }
    }

    public static func run(_ exe: String, _ args: [String]) -> String {
        let p = Process(), o = Pipe()
        p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
        p.standardOutput = o; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return String(decoding: d, as: UTF8.self)
    }

    /// Identifies a process across pid reuse.
    public static func startTime(_ pid: Int32) -> UInt64 {
        var b = proc_bsdinfo(); let n = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &b, n) == n ? b.pbi_start_tvsec * 1_000_000 + b.pbi_start_tvusec : 0
    }

    // MARK: naming

    /// The outermost .app, so a browser's helpers count as the browser.
    public static func bundle(_ path: String) -> String? {
        guard let r = path.range(of: ".app/") else { return nil }
        return String(path[..<r.lowerBound]) + ".app"
    }
    public static func name(_ path: String) -> String {
        if let b = bundle(path) { return String((b as NSString).lastPathComponent.dropLast(4)) }
        // ".../claude/versions/2.1.0" should read "claude", not "2.1.0"
        for part in path.split(separator: "/").reversed() where !(part.first?.isNumber ?? true) && !["versions", "bin"].contains(part) {
            return tidy(String(part))
        }
        return (path as NSString).lastPathComponent
    }
    /// "com.maker.product.engine" reads better as "Product Engine".
    static func tidy(_ n: String) -> String {
        let p = n.split(separator: ".")
        guard p.count >= 3, ["com", "org", "io", "net", "dev", "app"].contains(String(p[0])) else { return n }
        return p.dropFirst(2).map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
    /// The app responsible for a process: itself if it is an app, otherwise the nearest app that started it.
    public static func owner(_ p: Proc, _ all: ProcessTable) -> Proc {
        var cur = p, hops = 0
        while bundle(cur.path) == nil, cur.ppid > 1, let up = all[cur.ppid], hops < 30 { cur = up; hops += 1 }
        return cur
    }

    public static func usage(_ all: ProcessTable) -> [Usage] {
        var sum: [String: Usage] = [:]
        for p in all.values {
            let o = owner(p, all), n = name(o.path)
            sum[n, default: Usage(name: n, bundlePath: bundle(o.path))].memory += p.memory
            sum[n]!.cpu += p.cpu
        }
        return Array(sum.values)
    }

    // MARK: choosing what to pause

    /// Never paused: security tools, remote access, calls in progress, and the places you would fix things from.
    public static let alwaysProtected: Set<String> = Set([
        "PanicGuard", "Finder", "Dock", "Activity Monitor", "loginwindow", "WindowServer",
        "Terminal", "iTerm", "iTerm2", "Warp", "Ghostty", "kitty", "Alacritty", "WezTerm",
        "zsh", "bash", "fish", "tmux", "ssh", "sshd", "mosh-server", "Claude",
        "zoom.us", "Microsoft Teams", "FaceTime", "Webex", "Tailscale",
        "Microsoft Defender", "Microsoft Intune Agent", "Company Portal", "CleanMyMac", "CrowdStrike Falcon", "1Password",
    ].map { $0.lowercased() })
    static let systemPrefixes = ["/System/", "/usr/", "/sbin/", "/bin/", "/Library/"]

    public static func candidates(_ all: ProcessTable, me: UInt32 = getuid(), selfPid: Int32 = getpid(),
                                  protected extra: Set<String> = [], excluding: Set<Int32> = [],
                                  atLeast: UInt64 = 2 << 30) -> [Candidate] {
        let extra = Set(extra.map { $0.lowercased() })
        var units: [String: Candidate] = [:]
        for p in all.values where p.uid == me && p.pid != selfPid && p.pid > 1 && !excluding.contains(p.pid) {
            guard !systemPrefixes.contains(where: { p.path.hasPrefix($0) }) else { continue }
            let n = name(p.path), low = n.lowercased()
            guard !alwaysProtected.contains(low), !extra.contains(low) else { continue }
            let b = bundle(p.path), key = b ?? "pid \(p.pid)"
            if var u = units[key] {
                u.pids.append(p.pid); u.memory += p.memory
                if isMain(p, b) && !(all[u.mainPid].map { isMain($0, b) } ?? false) || (isMain(p, b) && p.pid < u.mainPid) { u.mainPid = p.pid }
                units[key] = u
            } else {
                let o = owner(p, all)
                units[key] = Candidate(name: n, bundlePath: b, pids: [p.pid], mainPid: p.pid, memory: p.memory,
                                       startedBy: b == nil && o.pid != p.pid ? name(o.path) : nil)
            }
        }
        return units.values.filter { $0.memory >= atLeast }.sorted { ($0.memory, $1.mainPid) > ($1.memory, $0.mainPid) }
    }
    private static func isMain(_ p: Proc, _ b: String?) -> Bool {
        b.map { (p.path as NSString).deletingLastPathComponent == $0 + "/Contents/MacOS" } ?? true
    }
}
