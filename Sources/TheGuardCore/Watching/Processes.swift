import Darwin
import Foundation

public struct Proc: Equatable, Sendable {
    public var pid, ppid: Int32
    public var uid: UInt32
    public var path: String
    public var memory: UInt64
    public var cpu: Double             // percent of one core
    public var start: UInt64           // when it started, read with everything else so a pid reused later is told apart. 0 for other people's
    public init(pid: Int32, ppid: Int32, uid: UInt32, path: String, memory: UInt64 = 0, cpu: Double = 0, start: UInt64 = 0) {
        self.pid = pid; self.ppid = ppid; self.uid = uid; self.path = path; self.memory = memory; self.cpu = cpu; self.start = start
    }
    /// Whether it was already running at `by`, a time in seconds. A number is used again after its process ends, so a later start means another program.
    public func began(by: Int) -> Bool { start > 0 && start / 1_000_000 <= UInt64(max(0, by)) + 5 }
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
    /// The processes that were chosen, by start time as they were seen. Pausing reaches only these, however long it takes to get there.
    /// Keep unreadable start times as zero. Only manually constructed choices omit the map.
    public var starts: [Int32: UInt64]
    public init(name: String, bundlePath: String?, pids: [Int32], mainPid: Int32, memory: UInt64, startedBy: String?, starts: [Int32: UInt64] = [:]) {
        self.name = name; self.bundlePath = bundlePath; self.pids = pids; self.mainPid = mainPid; self.memory = memory; self.startedBy = startedBy; self.starts = starts
    }
}

/// What each process held over the last 40 seconds, so growth can be told from size. Used from one queue.
public final class Holdings: @unchecked Sendable {
    private var past: [(Date, [Int32: UInt64])] = []
    public init() {}
    /// Nothing older than a minute. What the Mac held hours ago says nothing about now.
    public var earlier: [Int32: UInt64] { past.first { Date().timeIntervalSince($0.0) <= 60 }?.1 ?? [:] }
    public func note() {
        if let l = past.last, Date().timeIntervalSince(l.0) < 8 { return }
        past.append((Date(), Processes.snapshot(cpu: false).mapValues(\.memory))); past.removeAll { Date().timeIntervalSince($0.0) > 40 }
    }
}

/// The name an app gives itself, for the few whose folder has a technical one. Looked up once.
enum Titles {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var known: [String: String?] = [:], shelves: [String: String?] = [:]
    /// What kind of app it says it is.
    static func category(_ b: String) -> String? {
        lock.lock(); defer { lock.unlock() }; if let k = shelves[b] { return k }
        let v = NSDictionary(contentsOfFile: b + "/Contents/Info.plist")?["LSApplicationCategoryType"] as? String; shelves[b] = .some(v); return v
    }
    static func of(_ b: String) -> String? {
        lock.lock(); defer { lock.unlock() }; if let k = known[b] { return k }
        let i = NSDictionary(contentsOfFile: b + "/Contents/Info.plist"), n = (i?["CFBundleDisplayName"] ?? i?["CFBundleName"]) as? String
        known[b] = .some(n.flatMap { $0.isEmpty || $0.split(separator: ".").count > 2 ? nil : $0 }); return known[b]!
    }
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
            // Only one's own can be paused, and only their start can be read without privilege.
            out[pid] = Proc(pid: pid, ppid: Int32(b.pbsi_ppid), uid: b.pbsi_uid, path: String(cString: buf), memory: footprint(pid), start: b.pbsi_uid == getuid() ? startTime(pid) : 0)
        }
        // A virtual machine is started by macOS for an app, so by its parent it would be nobody's.
        for (pid, p) in out where p.ppid == 1 && p.path.hasSuffix(machine) { if let r = responsible?(pid), r > 1, r != pid, out[r] != nil { out[pid]!.ppid = r } }
        if cpu { addPS(&out) }
        return out
    }

    static let machine = "/com.apple.Virtualization.VirtualMachine"
    /// The app macOS itself holds responsible for a process. It is what the privacy settings go by, but isn't in the public headers, so it may be missing.
    static let responsible: (@convention(c) (pid_t) -> pid_t)? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid").map { unsafeBitCast($0, to: (@convention(c) (pid_t) -> pid_t).self) }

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

    public static func path(_ pid: Int32) -> String? { var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN)); return proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : nil }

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
        if let b = bundle(path) { let n = String((b as NSString).lastPathComponent.dropLast(4)); return n.contains(".") ? Titles.of(b) ?? tidy(n) : n }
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

    public static func usage(_ all: ProcessTable, except: Set<Int32> = []) -> [Usage] {
        var sum: [String: Usage] = [:]
        for p in all.values where !except.contains(p.pid) {
            let o = owner(p, all), n = name(o.path)
            sum[n, default: Usage(name: n, bundlePath: bundle(o.path))].memory += p.memory
            sum[n]!.cpu += p.cpu
        }
        return Array(sum.values)
    }

    // MARK: choosing what to pause

    /// Never paused: security tools, remote access, calls in progress, and the places you would fix things from.
    public static let alwaysProtected: Set<String> = Set([
        "TheGuard", "Finder", "Dock", "Activity Monitor", "loginwindow", "WindowServer",
        "Terminal", "iTerm", "iTerm2", "Warp", "Ghostty", "kitty", "Alacritty", "WezTerm",
        "zsh", "bash", "fish", "tmux", "ssh", "sshd", "mosh-server", "Claude",
        "zoom.us", "Microsoft Teams", "FaceTime", "Webex", "Tailscale",
        "Dropbox", "OneDrive", "Google Drive", "Docker", "OrbStack", "Parallels Desktop", "VMware Fusion", "UTM", "qemu-system-aarch64", "qemu-system-x86_64",      // freezing these hangs folders, or whole machines inside them
        "Karabiner-Elements", "BetterTouchTool", "Keyboard Maestro", "Hammerspoon", "TandemClick",       // these sit between you and the keyboard
        "Microsoft Defender", "Microsoft Intune Agent", "Company Portal", "CleanMyMac", "CrowdStrike Falcon", "1Password",
    ].map { $0.lowercased() })
    static let systemPrefixes = ["/System/", "/usr/", "/sbin/", "/bin/", "/Library/"]
    /// /usr/local is where people put their own tools, so it isn't part of macOS.
    public static func isSystem(_ path: String) -> Bool { !path.hasPrefix("/usr/local/") && systemPrefixes.contains { path.hasPrefix($0) } }
    static let shells: Set<String> = ["zsh", "bash", "sh", "fish", "dash", "login", "tmux"]
    /// Where programs are installed rather than dropped: by an administrator, a package manager, or the person's own installers.
    static let installedPrefixes = ["/Applications/", "/opt/homebrew/", "/usr/local/", "/nix/store/"]
    private static func installed(_ path: String, allowUserInstall: Bool) -> Bool {
        if installedPrefixes.contains(where: { path.hasPrefix($0) }) { return true }
        guard allowUserInstall else { return false }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count > 3 && parts[1] == "Users" && ["Applications", ".local", ".claude"].contains(parts[3])
    }

    /// Only hide an app from the Never pause picker if its protection is unconditional.
    /// A shell's memory can change, so keep it available for an explicit exemption.
    public static func alwaysSparedApplication(_ path: String) -> Bool {
        if isSystem(path) { return true }
        let n = name(path).lowercased()
        return alwaysProtected.contains(n) && !shells.contains(n) && installed(path, allowUserInstall: true)
    }

    public static func spared(_ p: Proc, extra: Set<String> = []) -> Bool {
        let n = name(p.path).lowercased()
        if extra.contains(n) { return true }
        guard alwaysProtected.contains(n) else { return false }
        if shells.contains(n) { return p.memory < 512 << 20 && installed(p.path, allowUserInstall: false) }
        return installed(p.path, allowUserInstall: true)
    }

    public static func candidates(_ all: ProcessTable, me: UInt32 = getuid(), selfPid: Int32 = getpid(),
                                  protected extra: Set<String> = [], excluding: Set<Int32> = [],
                                  atLeast: UInt64 = 2 << 30) -> [Candidate] {
        let extra = Set(extra.map { $0.lowercased() }), shielded = { (p: Proc) in spared(p, extra: extra) }
        var units: [String: Candidate] = [:]
        for p in all.values where p.uid == me && p.pid != selfPid && p.pid > 1 && !excluding.contains(p.pid) {
            let n = name(p.path); guard !isSystem(p.path), !shielded(p) else { continue }
            let o = owner(p, all); var b = bundle(p.path), key = b ?? "pid \(p.pid)"
            if b == nil, let ob = bundle(o.path), !isSystem(o.path), !shielded(o), o.uid == me, !excluding.contains(o.pid) {
                b = ob; key = ob               // a tool an app started is part of that app: pausing an editor without its compiler helps nobody
            } else if b == nil, let boss = boss(p, all), !shielded(boss) {
                key = "\(p.path) under \(boss.pid)"     // the workers of one build
            }
            if var u = units[key] {
                u.pids.append(p.pid); u.memory += p.memory; u.starts[p.pid] = p.start
                if isMain(p, b) && !(all[u.mainPid].map { isMain($0, b) } ?? false) || (isMain(p, b) && p.pid < u.mainPid) { u.mainPid = p.pid }
                units[key] = u
            } else {
                units[key] = Candidate(name: b.map { name($0 + "/") } ?? n, bundlePath: b, pids: [p.pid], mainPid: p.pid, memory: p.memory,
                                       startedBy: b == nil && o.pid != p.pid ? name(o.path) : nil, starts: [p.pid: p.start])
            }
        }
        // Two programs with one name get numbers, so a request can only mean one of them.
        let twins = Dictionary(grouping: units.values, by: \.name).filter { $0.value.count > 1 }
        return units.values.map { u in var u = u; if u.bundlePath == nil, twins[u.name] != nil { u.name += " (\(u.mainPid))" }; return u }
            .filter { $0.memory >= atLeast }.sorted { ($0.memory, $1.mainPid) > ($1.memory, $0.mainPid) }
    }

    /// What started a program, looking past any shell in between: `make` runs its compilers through one.
    static func boss(_ p: Proc, _ all: ProcessTable) -> Proc? {
        var c = p, n = 0
        while let up = all[c.ppid], up.pid > 1, n < 10 { if !shells.contains(name(up.path)) { return up }; c = up; n += 1 }
        return nil
    }

    /// What to do when memory is nearly gone.
    public enum Rescue: Equatable { case pause([Candidate]), blame(String), nothing }
    /// Whatever is growing is the problem, so that goes first. Failing that, the biggest: a pause can be undone, and a Mac that has run out can't.
    /// It only declines when the cause is plain and can't be paused: something protected is growing and nothing else is.
    /// Size alone never counts against anything, because a virtual machine sitting on 8 GB is not a leak.
    public static func rescue(_ all: ProcessTable, before: [Int32: UInt64], me: UInt32 = getuid(), selfPid: Int32 = getpid(), protected: Set<String> = [], excluding: Set<Int32> = []) -> Rescue {
        func memory(_ p: [Int32]) -> UInt64 { p.reduce(0) { $0 + (all[$1]?.memory ?? 0) } }
        /// A process that wasn't there before is only a sign of trouble once it's large. A new browser tab isn't a leak.
        func growth(_ p: [Int32]) -> UInt64 {
            guard !before.isEmpty else { return 0 }
            return p.reduce(0) { t, i in let now = all[i]?.memory ?? 0; guard let was = before[i] else { return t + (now >= 2 << 30 ? now : 0) }; return t + (now > was ? now - was : 0) }
        }
        let c = candidates(all, me: me, selfPid: selfPid, protected: protected, excluding: excluding, atLeast: 1 << 30)
            .map { c in let g = growth(c.pids); return (c, g >= 256 << 20 ? (1, g) : (0, c.memory)) }.sorted { $0.1 > $1.1 }
        let ours = Set(candidates(all, me: me, selfPid: selfPid, protected: protected, excluding: excluding, atLeast: 0).flatMap(\.pids)).union(excluding)
        let others = Dictionary(grouping: all.values.filter { !ours.contains($0.pid) }) { name(owner($0, all).path) }.mapValues { $0.map(\.pid) }
        if let w = others.map({ ($0.key, growth($0.value)) }).max(by: { $0.1 < $1.1 }), w.1 >= 512 << 20, c.first.map({ $0.1.0 == 0 }) ?? true { return .blame(w.0) }
        if !c.isEmpty { return .pause(c.map(\.0)) }
        if let w = others.map({ ($0.key, memory($0.value)) }).max(by: { $0.1 < $1.1 }), w.1 >= 1 << 30 { return .blame(w.0) }
        return .nothing
    }

    /// Who is really asking. The nearest program that isn't us or a shell, where it runs, and where it lives if that isn't a normal place.
    public static func caller(_ p: Proc, _ all: ProcessTable) -> String {
        var c = p
        while name(c.path) == "TheGuard" || shells.contains(name(c.path)), let up = all[c.ppid], up.pid > 1 { c = up }
        let n = name(c.path), o = name(owner(c, all).path), inside = o != n && bundle(owner(c, all).path) != nil ? ", in \(o)," : ""
        // Anyone can name a folder "System Settings.app". Only an administrator's folders are taken at their word.
        if let b = bundle(c.path), !["/Applications/", "/System/", "/Library/"].contains(where: { b.hasPrefix($0) }) { return "\u{201C}\(Words.clean(n, 40))\u{201D} from \(Words.clean(home((b as NSString).deletingLastPathComponent), 50))" }
        return Words.clean(n, 40) + inside
    }
    public static func home(_ s: String) -> String { s.replacingOccurrences(of: NSHomeDirectory(), with: "~") }
    private static func isMain(_ p: Proc, _ b: String?) -> Bool {
        b.map { (p.path as NSString).deletingLastPathComponent == $0 + "/Contents/MacOS" } ?? true
    }
}
