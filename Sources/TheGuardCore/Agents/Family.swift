import Darwin
import Foundation
import Security

/// One process of an agent's family. `id` is the number macOS gives a process once and never reuses. It survives a change of program, and so does `parent`: who really started it, even after launchd has taken it in.
public struct Kin: Equatable, Sendable {
    public var pid, ppid: Int32, id, parent, start: UInt64, uid: UInt32, path: String, bytes: UInt64 = 0
    public var own = false                    // the agent itself, not work it started
    public var loose = false                  // no longer hangs from the agent, because what started it has gone
    public var kept = false                   // how the agent reaches TheGuard. Freezing that would stop it answering
    /// Apple's own tools live inside Xcode. They aren't Xcode.
    public var name: String { path.contains("/Contents/Developer/") ? (path as NSString).lastPathComponent : Processes.name(path) }
    public init(pid: Int32, ppid: Int32, id: UInt64, parent: UInt64, start: UInt64 = 0, uid: UInt32 = getuid(), path: String, bytes: UInt64 = 0, own: Bool = false, loose: Bool = false, kept: Bool = false) {
        self.pid = pid; self.ppid = ppid; self.id = id; self.parent = parent; self.start = start; self.uid = uid; self.path = path; self.bytes = bytes; self.own = own; self.loose = loose; self.kept = kept
    }
}
/// An agent: one program, by its own number, and the name macOS vouches for. Never what it calls itself.
public struct AgentID: Equatable, Hashable, Sendable {
    public var id: UInt64, pid: Int32, name: String, isApp: Bool
    public init(id: UInt64, pid: Int32, name: String, isApp: Bool = false) { self.id = id; self.pid = pid; self.name = name; self.isApp = isApp }
}
/// An agent and everything it started, as measured at one moment.
public struct Family: Equatable, Sendable {
    public var agent: AgentID, kin: [Kin], readable: Bool
    public var load: Double?                  // 0 to 100, of the whole computer. nil on the first look
    /// Graphics use is only known while someone is looking.
    public mutating func add(graphics: [Int32: Double]) { if !graphics.isEmpty { load = min(100, max(load ?? 0, kin.reduce(0) { $0 + (graphics[$1.pid] ?? 0) })) } }
    public init(agent: AgentID, kin: [Kin], readable: Bool = true) { self.agent = agent; self.kin = kin; self.readable = readable }
    static let us = Processes.path(getpid()) ?? ""
    func mb(_ p: (Kin) -> Bool) -> Int { Int(kin.filter(p).reduce(0) { $0 + $1.bytes } >> 20) }
    public var ownMB: Int { mb { $0.own } }
    public var work: [Kin] { kin.filter { !$0.own && !$0.kept } }
    public var looseMB: Int { mb { $0.loose && !$0.own && !$0.kept } }

    /// The app in front, if the agent started it, with everything that belongs to it. A terminal in front has the agent inside it, and that spares nothing.
    public func around(_ front: Set<Int32>) -> Set<Int32> {
        var out = front, apps: Set<String> = []
        for k in work where front.contains(k.pid) { if let b = Processes.bundle(k.path) { apps.insert(b) } }
        guard work.contains(where: { front.contains($0.pid) }) else { return front }
        for k in work { if let b = Processes.bundle(k.path), apps.contains(b) { out.insert(k.pid) } }
        var n = -1; while n != out.count { n = out.count; for k in work where out.contains(k.ppid) { out.insert(k.pid) } }
        return out
    }
    /// What can be frozen: work the agent started. Never the agent, its line to TheGuard, a shell, or anything protected, because then it couldn't answer or you couldn't get in.
    /// Pieces under 100 MB are left alone unless `all` is set: they are usually an agent's own small tools, and freezing them frees nothing.
    /// `heaviest` takes only the largest jobs, up to half of what could be held, because an agent can run several sessions and most of them did nothing wrong.
    public func holdable(protected extra: Set<String> = [], excluding: Set<Int32> = [], all: Bool = false, heaviest: Bool = false, me: UInt32 = getuid()) -> (Candidate, only: [Int32: UInt64])? {
        let extra = Set(extra.map { $0.lowercased() }), by = Dictionary(kin.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        func top(_ k: Kin) -> Int32 { var c = k, n = 0; while let up = by[c.ppid], !up.own, n < 40 { c = up; n += 1 }; return c.pid }
        var size: [Int32: UInt64] = [:]; for k in work { size[top(k), default: 0] += k.bytes }
        var list = work.filter { k in
            let n = k.name.lowercased()
            if Processes.shells.contains(n), k.bytes < 512 << 20 { return false }           // something that big is only called a shell
            return k.uid == me && k.pid > 1 && k.pid != getpid() && !excluding.contains(k.pid) && (Processes.shells.contains(n) || n == "theguard" && k.path != Self.us || !Processes.alwaysProtected.contains(n)) && !extra.contains(n) && (all || size[top(k), default: 0] >= 100 << 20)
        }
        if heaviest {
            var jobs: [Int32: UInt64] = [:], keep: Set<Int32> = [], sum: UInt64 = 0; for k in list { jobs[top(k), default: 0] += k.bytes }
            let half = jobs.values.reduce(0, +) / 2; for (t, n) in jobs.sorted(by: { ($0.value, $1.key) > ($1.value, $0.key) }) where keep.isEmpty || sum < half { keep.insert(t); sum += n }
            list = list.filter { keep.contains(top($0)) }
        }
        guard let big = list.max(by: { ($0.bytes, $1.pid) < ($1.bytes, $0.pid) }) else { return nil }
        return (Candidate(name: big.name, bundlePath: nil, pids: list.map(\.pid), mainPid: big.pid, memory: list.reduce(0) { $0 + $1.bytes }, startedBy: agent.name),
                Dictionary(list.map { ($0.pid, $0.start) }, uniquingKeysWith: { a, _ in a }))
    }
}

/// Works out which agent is asking, and measures every agent with everything it started.
///
/// **What counts as one agent.** The peer of the socket is only ever TheGuard's own small client, run by the agent, so the agent is found above it:
/// the outermost program under your terminal, or the AI app itself. Shells don't count, and neither does anything the agent started in between,
/// so an agent gets one share however many windows, sub-agents or scripts it asks through. It is remembered by macOS's number for that process,
/// not its pid or name, so the same agent is recognised across calls and across several connections, and a restarted one is new.
/// Two agents in two terminals are two. So are two sessions that an AI app keeps, when each is a program its maker signed as an agent and the app started it itself.
/// Whatever else asks through an app is the app, and what one orchestrator started is one, because whoever started them answers for them.
///
/// **Who belongs to an agent.** macOS keeps the number of the process that really started each one, even after that one is gone. So a helper that renames itself,
/// changes its process group or is handed to launchd still counts, as long as what started it was seen. macOS says when any member of a family
/// starts something, so a go-between is usually seen even if it lives under a millisecond.
/// **What can be missed.** A go-between so brief that it was gone before we looked (about 1 in 200 when tested), something an agent asks macOS to start for it
/// (`open`, `launchctl`), and what was running and already orphaned before the agent first spoke to TheGuard.
/// Programs of another user can be counted but not measured. All of it still counts as memory in use, so it can never be given away twice.
/// Containers aren't children of whoever asked for them. `Started` works out whose they are.
public final class Families: @unchecked Sendable {
    private let lock = NSLock()
    // Surviving helpers are observations only. Never put them back in roots or grant control.
    public struct Survivor: Identifiable, Sendable, Equatable {
        public var id: UInt64 { process.id }
        public let agent: String, since: Int
        public var process: Kin
        public var cpu: Double?
        fileprivate var ticks: UInt64, at: UInt64
    }
    private var survivors: [UInt64: Survivor] = [:]
    public var remaining: [Survivor] {
        lock.lock(); defer { lock.unlock() }
        return survivors.values.sorted { $0.process.bytes > $1.process.bytes }
    }
    private func refreshSurvivors() {
        let now = mach_absolute_time()
        for (id, var row) in survivors {
            let k = row.process
            guard let u = Self.unique(k.pid), u.id == id, let b = Self.short(k.pid), b.pbsi_uid == getuid(),
                  Processes.startTime(k.pid) == k.start else { survivors[id] = nil; continue }
            let cost = Self.cost(k.pid)
            guard Self.number(k.pid) == id else { survivors[id] = nil; continue }
            row.process.bytes = cost.bytes
            row.cpu = now > row.at && cost.time >= row.ticks && cost.bytes > 0 ? Double(cost.time - row.ticks) * 100 / Double(now - row.at) : nil
            row.at = now; row.ticks = cost.time; survivors[id] = row
        }
    }
    private var roots: [UInt64: AgentID] = [:], owner: [UInt64: UInt64] = [:], missed: [UInt64: Int] = [:], paths: [UInt64: (Int32, String)] = [:], line: Set<UInt64> = []
    private var busy: [UInt64: UInt64] = [:], timed: UInt64 = 0
    private var watching: Set<UInt64> = [], queue: Int32 = -1

    public init() {}
    deinit { if queue >= 0 { close(queue) } }
    public var isEmpty: Bool { lock.lock(); defer { lock.unlock() }; return roots.isEmpty }

    // MARK: asking macOS

    /// This program, by where it is. A helper that merely calls itself TheGuard gets no special treatment.
    static let me = Family.us

    private struct Unique { var a: UInt64 = 0, b: UInt64 = 0, id: UInt64 = 0, parent: UInt64 = 0, version: Int32 = 0, parentVersion: Int32 = 0, c: UInt64 = 0, d: UInt64 = 0 }      // proc_uniqidentifierinfo
    private static func unique(_ pid: Int32) -> Unique? { var u = Unique(); let n = Int32(MemoryLayout<Unique>.size); return proc_pidinfo(pid, 17, 0, &u, n) == n ? u : nil }
    public static func number(_ pid: Int32) -> UInt64? { unique(pid)?.id }
    private static func short(_ pid: Int32) -> proc_bsdshortinfo? { var b = proc_bsdshortinfo(); let n = Int32(MemoryLayout<proc_bsdshortinfo>.size); return proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &b, n) == n ? b : nil }
    /// The app macOS holds responsible for a process. It needs no permission, but isn't in a header, so it's allowed to be missing.
    private static let responsible: (@convention(c) (Int32) -> Int32)? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid").map { unsafeBitCast($0, to: (@convention(c) (Int32) -> Int32).self) }

    /// What the kernel checked a program's signature to be when it started. It still knows once the file is gone.
    struct Seal: Equatable, Sendable { var id: String, team: String? }
    // Not in a header either. Without it, nobody is taken for us by this.
    private static let codeSigning: (@convention(c) (Int32, UInt32, UnsafeMutableRawPointer?, Int) -> Int32)? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "csops").map { unsafeBitCast($0, to: (@convention(c) (Int32, UInt32, UnsafeMutableRawPointer?, Int) -> Int32).self) }
    static func seal(_ pid: Int32) -> Seal? {
        func text(_ what: UInt32) -> String? {
            var b = [UInt8](repeating: 0, count: 1024); guard let f = codeSigning, f(pid, what, &b, b.count) == 0 else { return nil }
            let s = String(decoding: b.dropFirst(8).prefix { $0 != 0 }, as: UTF8.self); return s.isEmpty ? nil : s       // a kind and a length come first
        }
        return text(11 /* CS_OPS_IDENTITY */).map { Seal(id: $0, team: text(14 /* CS_OPS_TEAMID */)) }
    }
    private static let mySeal = seal(getpid())
    /// After an update, agents that were already connected still run the copy it replaced, and macOS no longer says where that was.
    /// Only asked when there is no path: a program signed as this one, by whoever signed this one, is its line to us.
    var ours: (Int32) -> Bool = { pid in mySeal != nil && short(pid)?.pbsi_uid == getuid() && seal(pid) == mySeal }

    private func look(_ pid: Int32, _ u: Unique) -> Kin? {
        guard let b = Self.short(pid) else { return nil }
        let path: String
        if let p = paths[u.id], p.0 == u.version { path = p.1 } else if let p = Processes.path(pid) ?? (ours(pid) ? Self.me : nil) { path = p; paths[u.id] = (u.version, p) } else { return nil }       // the version changes when it becomes another program
        return Kin(pid: pid, ppid: Int32(b.pbsi_ppid), id: u.id, parent: u.parent, start: Processes.startTime(pid), uid: b.pbsi_uid, path: path)
    }

    // MARK: who is asking

    /// The agent behind a caller. `connects` marks what lies between it and TheGuard as its line to us.
    /// Only an agent that is about to take part is remembered. Reading, and a person's own `--pause`, say who it is and leave no trace.
    public enum Asking: Sendable { case takesPart, acts, looks }
    public func agent(of pid: Int32, connects: Bool = false, _ asking: Asking = .takesPart) -> AgentID? {
        lock.lock(); defer { lock.unlock() }
        var seen = walk(pid), tries = 0
        while !seen.whole, tries < 5 { tries += 1; usleep(3_000); seen = walk(pid) }
        let chain = seen.chain, inside = nested(chain)
        if let i = chain.firstIndex(where: { root($0) != nil }), let r = inside == nil || !root(chain[i])!.isApp ? root(chain[i]) : roots[chain[inside!].id] {
            for k in chain[...(max(i, chain.firstIndex { $0.id == r.id } ?? i))] { owner[k.id] = r.id }; if connects { line.formUnion(chain.prefix { $0.id != r.id }.map(\.id)) }; return r
        }
        // Half a chain would make somebody new out of whoever came last, and they would lose their claim. Better to say it can't be seen.
        guard seen.whole || inside != nil else { return nil }
        guard let (i, app, bare) = inside.map({ ($0, app: false, bare: false) }) ?? Self.outermost(chain) else { return nil }
        // Our own client, handed to launchd by something that was gone before we looked. Somebody started it, and a new name would give them a fresh share.
        if asking == .takesPart, chain.count == 1, let c = chain.first, c.path == Self.me, c.ppid <= 1, c.parent > 1 { return nil }
        if bare {
            // Nobody but a shell: a person at a terminal. Everything else they run there is theirs, so only the one command takes part.
            guard asking == .takesPart else { let s = chain.last { Processes.shells.contains($0.name) && !Self.ends.contains($0.name) } ?? chain[0]; return AgentID(id: s.id, pid: s.pid, name: Self.typed) }
        } else if asking == .looks { return AgentID(id: chain[i].id, pid: chain[i].pid, name: Self.name(chain[i], app: app), isApp: app) }
        let k = chain[i], n = bare ? Self.typed : Self.name(k, app: app), twins = roots.values.filter { $0.name == n || $0.name.hasPrefix(n + " (") }
        let a = AgentID(id: k.id, pid: k.pid, name: n + (twins.isEmpty ? "" : " (\(k.pid))"), isApp: app)
        remember(a, chain: chain[...i]); if connects { line.formUnion(chain[..<i].map(\.id)) }
        return a
    }
    // Called with the family lock held. Also lets tests register a synthetic parent directly.
    func remember(_ a: AgentID, chain: ArraySlice<Kin>) {
        roots[a.id] = a; owner[a.id] = a.id
        for x in chain { owner[x.id] = a.id }
        follow([(a.pid, a.id)])
    }
    static let typed = "A terminal command"
    /// Who a process belongs to, by itself or by what really started it.
    private func root(_ k: Kin) -> AgentID? { owner[k.id].flatMap { roots[$0] } ?? owner[k.parent].flatMap { roots[$0] } }
    /// The caller and everything above it. `whole` is false if something of the person's own couldn't be read on the way up. Another user's program ends it: that is where their session starts.
    private func walk(_ pid: Int32) -> (chain: [Kin], whole: Bool) {
        var chain: [Kin] = [], c = pid
        while c > 1, chain.count < 60 {
            guard !blind(c), let u = Self.unique(c), let k = look(c, u) else { return (chain, !chain.isEmpty && kill(c, 0) != 0 && errno == EPERM) }
            chain.append(k); c = k.ppid
        }
        return (chain, !chain.isEmpty)
    }
    /// For tests: a process that can't be read just now.
    var blind: (Int32) -> Bool = { _ in false }
    /// A session that an AI app started itself, with nothing but the app's own programs in between: an agent of its own. The topmost one, so what it starts still counts as it.
    func nested(_ chain: [Kin]) -> Int? {
        chain.indices.dropLast().last { i in
            guard let b = Processes.bundle(chain[i + 1].path), Privacy.isAI(chain[i + 1].name), Processes.bundle(chain[i].path) != b, session(chain[i]) else { return false }
            var j = i + 1; while j + 1 < chain.count, Processes.bundle(chain[j + 1].path) == b { j += 1 }
            return chain[j].ppid <= 1
        }
    }
    /// Only a signature counts here. By name alone, anything in an app could make itself a new agent, with a fresh share, whenever it liked.
    lazy var session: (Kin) -> Bool = { [unowned self] k in
        guard k.name == "claude" else { return false }
        if let known = sessions[k.id] { return known }
        let yes = Self.signature(k.pid).map { Self.signed[$0] != nil } ?? false; sessions[k.id] = yes; return yes
    }
    private var sessions: [UInt64: Bool] = [:]
    /// Where in the chain, from the caller up, the agent is. `bare` means there is none: a person typed it, and only the caller itself can take part.
    static func outermost(_ chain: [Kin]) -> (Int, app: Bool, bare: Bool)? {
        var best: Int?, i = 0, shell = false
        while i < chain.count {
            let k = chain[i], n = k.name
            if n == "TheGuard" || Processes.shells.contains(n) { shell = shell || n != "TheGuard"; i += 1; continue }
            if ends.contains(n.lowercased()) { break }
            if let b = Processes.bundle(k.path), !k.path.contains("/Contents/Developer/") {
                var j = i; while j + 1 < chain.count, Processes.bundle(chain[j + 1].path) == b { j += 1 }
                if chain[j].ppid <= 1 {
                    if Privacy.isAI(n) || best == nil && !shell { return (j, true, false) }
                    break                                  // an editor with a terminal in it is where a person works, not an agent
                }      // a real app, not a tool that happens to be packed like one
            }
            best = i; i += 1
        }
        if let best { return (best, false, false) }
        return chain.isEmpty ? nil : (0, false, true)
    }
    /// Where a person's own session starts. Nothing above these is an agent.
    static let ends: Set<String> = ["terminal", "iterm", "iterm2", "warp", "ghostty", "kitty", "alacritty", "wezterm", "sshd", "sshd-session", "mosh-server", "screen", "zellij", "login", "tmux"]

    /// Signed programs whose file name says less than their signature does.
    private static let signed = ["com.anthropic.claude-code": "Claude Code"]
    static func name(_ k: Kin, app: Bool) -> String {
        if !app, k.name == "claude", let s = signature(k.pid), let n = signed[s] { return n }
        // Anyone can name a folder "System Settings.app". Only an administrator's folders are taken at their word.
        if app, let b = Processes.bundle(k.path), !["/Applications/", "/System/", "/Library/"].contains(where: { b.hasPrefix($0) }) { return "“\(Words.clean(k.name, 40))” from \(Words.clean(Processes.home((b as NSString).deletingLastPathComponent), 50))" }
        return Words.clean(k.name, 40)
    }
    /// What the running program is signed as, if Apple vouches for who signed it.
    private static func signature(_ pid: Int32) -> String? {
        var code: SecCode?, rule: SecRequirement?, still: SecStaticCode?, info: CFDictionary?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: pid] as CFDictionary, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString("anchor apple generic and certificate leaf[subject.OU] = \"Q6L2SF6YDW\"" as CFString, [], &rule) == errSecSuccess,
              SecCodeCheckValidity(code, [], rule) == errSecSuccess, SecCodeCopyStaticCode(code, [], &still) == errSecSuccess, let still,
              SecCodeCopySigningInformation(still, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { return nil }
        return (info as? [CFString: Any])?[kSecCodeInfoIdentifier] as? String
    }

    // MARK: measuring

    /// Every agent still running, and all it started. Only asks the system: no files, no other programs.
    public func sample() -> [UInt64: Family] {
        lock.lock(); defer { lock.unlock() }
        if !survivors.isEmpty { refreshSurvivors() }
        guard !roots.isEmpty else { return [:] }
        var pids = [Int32](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 128)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        guard n > 0 else { return roots.mapValues { Family(agent: $0, kin: [], readable: false) } }
        var all: [(Int32, Unique)] = []; all.reserveCapacity(Int(n))
        for p in pids.prefix(Int(n)) where p > 0 { if let u = Self.unique(p) { all.append((p, u)) } }
        all.sort { $0.1.id < $1.1.id }                     // whoever starts another always has the lower number
        var out: [UInt64: [Kin]] = [:], spent: [UInt64: UInt64] = [:], live = Set<UInt64>(), fresh: [(Int32, UInt64)] = [], mine: [UInt64: Int32] = [:], hangs: [Int32: Bool] = [:]
        for (id, a) in roots where a.isApp { mine[id] = a.pid }
        var apart = Set<UInt64>()                          // sessions in an app that have never asked, and what they started. Not the app's work
        for (pid, u) in all {
            live.insert(u.id)
            var o = owner[u.id] ?? owner[u.parent]
            if o == nil, !mine.isEmpty, u.parent > 1, let b = Self.short(pid), b.pbsi_ppid == 1, let r = Self.responsible?(pid) {
                o = mine.first { $0.value == r }?.key       // an app's orphan: macOS still says whose it is
            }
            // What an app keeps for a session isn't the app's. That can turn out later, when the session asks for itself.
            if let was = o, roots[was]?.isApp == true, was != u.id {
                if let now = owner[u.parent], now != was, roots[now] != nil { o = now; owner[u.id] = now }
                else if apart.contains(u.parent) || isSession(pid, u, of: was) { apart.insert(u.id); owner[u.id] = nil; continue }
            }
            guard let o, let root = roots[o], let k = look(pid, u) else { continue }
            if owner[u.id] == nil { fresh.append((pid, u.id)) }; owner[u.id] = o
            var x = k; let m = Self.cost(pid); x.bytes = m.bytes; spent[u.id] = m.time
            x.own = k.id == root.id || root.isApp && Processes.bundle(k.path) != nil && Processes.bundle(k.path) == Processes.bundle(paths[root.id]?.1 ?? "") && !k.path.contains("/Contents/Developer/")
            x.loose = k.id != root.id && !(hangs[k.ppid] ?? false); hangs[pid] = !x.loose
            x.kept = !x.own && x.bytes < 512 << 20 && (k.path == Self.me || line.contains(k.id))        // anything bigger isn't a line to us, it's work
            out[o, default: []].append(x)
        }
        // Someone who has gone is remembered for one more look, so that whatever it started is still recognised.
        for id in owner.keys where !live.contains(id) { missed[id, default: 0] += 1; if missed[id]! > 2 { owner[id] = nil; missed[id] = nil; line.remove(id) } }
        paths = paths.filter { live.contains($0.key) }; sessions = sessions.filter { live.contains($0.key) }; watching.formIntersection(live)
        // An agent that has closed answers for nothing any more, even if something it started is still here, and frozen. A launcher that only stepped aside still has its line to us.
        for (id, a) in roots where !live.contains(id) && out[id]?.contains(where: \.kept) != true && Self.unique(a.pid)?.id != id {
            for k in out[id] ?? [] where !k.own && !k.kept && k.uid == getuid() && k.start > 0 && survivors.count < 256 {
                survivors[k.id] = Survivor(agent: a.name, since: Desk.uptime(), process: k, ticks: spent[k.id] ?? 0, at: mach_absolute_time())
            }
            roots[id] = nil; owner = owner.filter { $0.value != id }
        }
        follow(fresh)
        // Work done since the last look. Two looks at almost the same moment would say nothing, so the older one is kept.
        let at = mach_absolute_time(), span = Double(at - timed), old = busy, known = timed > 0; var loads: [UInt64: Double] = [:]
        let cores = Double(ProcessInfo.processInfo.activeProcessorCount)
        func since(_ x: Kin) -> Double { guard let was = old[x.id], let now = spent[x.id], now > was else { return 0 }; return Double(now - was) }
        if known { for (id, k) in out { var ticks = 0.0; for x in k { ticks += since(x) }; loads[id] = min(100.0, ticks / max(1.0, span) / cores * 100.0) } }
        if !known || span > Self.second { busy = spent; timed = at } else { loads = loads.isEmpty ? [:] : lastLoads }; lastLoads = loads
        return roots.mapValues { a in
            let k = out[a.id] ?? []; var f = Family(agent: a, kin: k, readable: k.contains { $0.id == a.id && ($0.bytes > 0 || $0.uid != getuid()) } || !live.contains(a.id)); f.load = loads[a.id]; return f
        }
    }

    /// A session started by the app itself, not by something the app runs.
    private func isSession(_ pid: Int32, _ u: Unique, of app: UInt64) -> Bool {
        guard let k = look(pid, u), session(k), let up = Self.unique(k.ppid), let above = look(k.ppid, up), let b = Processes.bundle(paths[app]?.1 ?? "") else { return false }
        return Processes.bundle(above.path) == b && Processes.bundle(k.path) != b
    }
    private var lastLoads: [UInt64: Double] = [:]
    private static let second: Double = { var t = mach_timebase_info(); mach_timebase_info(&t); return 1e9 * Double(t.denom) / Double(max(1, t.numer)) }()
    /// Memory held and processor time spent, in one question. Both times are in the clock's own units.
    private static func cost(_ pid: Int32) -> (bytes: UInt64, time: UInt64) {
        var r = rusage_info_v4(); let ok = withUnsafeMutablePointer(to: &r) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) } }
        return ok == 0 ? (r.ri_phys_footprint, r.ri_user_time &+ r.ri_system_time) : (0, 0)
    }

    // MARK: noticing new helpers as they start

    /// Asks to be told when any of these starts something.
    private func follow(_ p: [(Int32, UInt64)]) {
        if queue < 0 { queue = kqueue(); guard queue >= 0 else { return }; let q = queue; Thread.detachNewThread { [weak self] in Families.listen(q) { self?.started($0) ?? () } } }
        for (pid, id) in p where watching.count < 2_000 && watching.insert(id).inserted {
            var e = kevent(ident: UInt(pid), filter: Int16(EVFILT_PROC), flags: UInt16(EV_ADD | EV_CLEAR), fflags: UInt32(NOTE_FORK), data: 0, udata: nil); kevent(queue, &e, 1, nil, 0, nil)
        }
    }
    private static func listen(_ q: Int32, _ f: ([Int32]) -> Void) {
        var e = Array(repeating: kevent(ident: 0, filter: 0, flags: 0, fflags: 0, data: 0, udata: nil), count: 64), busy = 0, from = Date()
        while true {
            let n = kevent(q, nil, 0, &e, 64, nil); if n < 0 { if errno == EINTR { continue }; return }
            f(e.prefix(Int(n)).map { Int32($0.ident) })
            // A big build starts hundreds a second. Then a slower look is enough, and costs less.
            busy += 1; if busy > 50 { usleep(50_000) }; if Date().timeIntervalSince(from) > 1 { busy = 0; from = Date() }
        }
    }
    private func started(_ parents: [Int32]) {
        lock.lock(); defer { lock.unlock() }
        var kids = [Int32](repeating: 0, count: 512)
        for p in parents {
            guard let up = Self.unique(p), let o = owner[up.id] else { continue }
            let n = proc_listpids(6 /* PROC_PPID_ONLY */, UInt32(p), &kids, Int32(kids.count * 4)) / 4
            for k in kids.prefix(max(0, Int(n))) where k > 0 { if let u = Self.unique(k), owner[u.id] == nil, u.parent == up.id { owner[u.id] = o; follow([(k, u.id)]) } }
        }
    }

    /// Memory in use, as macOS counts it: what programs hold, what is locked, and what is compressed.
    public static func usedMB() -> Int? {
        let host = mach_host_self(); defer { mach_port_deallocate(mach_task_self_, host) }; return Sensors.memoryUsed(host: host).map { Int($0 >> 20) }       // the same figure people are shown
    }
}
