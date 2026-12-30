import Foundation

// What the reports of agent sessions add up to. No drawing and no reading of the computer here, so every rule can be tested.
// The same rules are in `portable/src/insight.rs`.

/// One limit of a subscription, as its provider last reported it.
public struct PlanLimit: Equatable, Identifiable, Sendable {
    /// What it belongs to: "Claude", or "Codex · work · spark" when an account or a group of models has a limit of its own.
    public var source: String
    /// How long the limit runs before it starts again. 0 when the provider didn't say.
    public var minutes: Int
    public var used: Double, resets: Int?, seen: Int
    /// When it would be used up at the rate of the last readings, if that is before it starts again.
    public var runsOut: Int?
    public var id: String { "\(source)/\(minutes)" }
    public init(source: String, minutes: Int, used: Double, resets: Int?, seen: Int, runsOut: Int? = nil) { self.source = source; self.minutes = minutes; self.used = used; self.resets = resets; self.seen = seen; self.runsOut = runsOut }

    public var title: String { Self.term(minutes) }
    /// What a limit that runs for so many minutes is called.
    public static func term(_ minutes: Int) -> String {
        switch minutes {
        case 0: return "Current limit"
        case 300: return "5-hour limit"
        case 1440: return "Daily limit"
        case 10_080: return "Weekly limit"
        case 40_320...44_640: return "Monthly limit"
        default: return "\(Insight.span(minutes * 60)) limit"
        }
    }
    /// A limit belongs to the account, so the newest report stands for every session. One that has started again since is dropped, because nothing is known about the new one.
    public static func latest(_ all: [PlanLimit], now: Int) -> [PlanLimit] {
        var best: [String: PlanLimit] = [:]
        for l in all where l.used.isFinite && l.used >= 0 && l.minutes >= 0 && l.seen <= now + 60 {
            if let r = l.resets { guard r > now, l.minutes == 0 || r <= now + l.minutes * 60 + 3600 else { continue } } else if now - l.seen > 3600 { continue }
            if best[l.id].map({ $0.seen < l.seen }) ?? true { best[l.id] = l }
        }
        return best.values.sorted { ($0.source, $0.minutes) < ($1.source, $1.minutes) }
    }
    /// The one that runs out first at this rate, or failing that the fuller one.
    public static func tightest(_ all: [PlanLimit], now: Int) -> PlanLimit? { all.max { $0.strain(now) < $1.strain(now) } }
    private func strain(_ now: Int) -> Double { used + (ahead(now) ? 25 : 0) }
    /// How much of its time has gone, 0 to 1. Nil when the provider didn't say when it starts again, or how long it runs.
    public func elapsed(_ now: Int) -> Double? { minutes == 0 ? nil : resets.map { min(1, max(0, 1 - Double($0 - now) / Double(minutes * 60))) } }
    /// Used faster than its time is passing, by enough to matter.
    public func ahead(_ now: Int) -> Bool { runsOut.map { $0 > now } ?? false || elapsed(now).map { used >= 25 && used > $0 * 100 + 10 } ?? false }
    public func words(_ now: Int) -> String {
        let old = now - seen > 3600 ? ", reported \(Insight.span(now - seen)) ago" : ""
        guard let resets else { return "Reset time not reported" + old }
        let pace = runsOut.map { $0 > now ? ", may run out in \(Insight.span($0 - now))" : "" } ?? ""
        return "Resets in \(Insight.span(resets - now))" + (!pace.isEmpty ? pace : ahead(now) ? ", going faster than the time" : "") + old
    }
}

/// A session that can't go on without a person, or doesn't seem to be getting anywhere.
public struct AgentNeed: Equatable, Identifiable, Sendable {
    public enum Kind: Int, Sendable { case approval, stall, failures, limited }
    public var id: String, name: String, kind: Kind, since: Int, pid: Int32?
    public init(id: String, name: String, kind: Kind, since: Int, pid: Int32? = nil) { self.id = id; self.name = name; self.kind = kind; self.since = since; self.pid = pid }
    /// Being throttled passes by itself, so nobody is called for it.
    public var calls: Bool { kind != .limited }
    /// Approvals first, and whoever has waited longest first.
    public static func queue(_ all: [AgentNeed]) -> [AgentNeed] { all.sorted { ($0.kind.rawValue, $0.since, $0.id) < ($1.kind.rawValue, $1.since, $1.id) } }
    public func words(_ now: Int) -> String {
        let t = Insight.span(now - since)
        switch kind {
        case .approval: return "Waited \(t) for approval"
        case .stall: return "No progress for \(t). It may be a long build"
        case .failures: return "Keeps failing or retrying"
        case .limited: return "Rate limited for \(t)"
        }
    }
    public static func title(_ n: Int) -> String { n == 1 ? "1 agent needs you" : "\(n) agents need you" }
}

/// What the mark in the menu bar says beside itself. Who waits for you and who is watching you are different things, so each has its own sign.
public struct BarSigns: Equatable, Sendable {
    public struct Sign: Equatable, Sendable { public var symbol, text, says: String }
    public var signs: [Sign]
    public init(signs: [Sign]) { self.signs = signs }
    public static func of(_ level: Level, needs: Int, watching: Int, limit: Double?, context: Double?) -> BarSigns {
        if level == .critical { return BarSigns(signs: []) }        // the mark alone, so nothing competes with it
        func count(_ n: Int) -> String { n > 9 ? "9+" : String(n) }
        var s: [Sign] = []
        if needs > 0 { s.append(Sign(symbol: "bubble.left.fill", text: count(needs), says: AgentNeed.title(needs))) }
        if watching > 0 { s.append(Sign(symbol: "eye.fill", text: count(watching), says: watching == 1 ? "1 app uses your microphone, camera or screen" : "\(watching) apps use your microphone, camera or screen")) }
        // Room in the menu bar is short, so a limit is only shown when it is nearly gone and nobody is waiting.
        if needs == 0 {
            if let l = limit, l >= 90 { s.append(Sign(symbol: "hourglass", text: "\(Int(min(100, l)))%", says: "\(Int(min(100, l)))% of a subscription limit used")) }
            else if let c = context, c >= 90 { s.append(Sign(symbol: "circle.bottomhalf.filled", text: "\(Int(min(100, c)))%", says: "A session\u{2019}s context is \(Int(min(100, c)))% full")) }
        }
        return BarSigns(signs: s)
    }
    public var says: String { signs.map(\.says).joined(separator: ". ") }
}

/// Whether trouble is with one session or with the provider behind several.
public struct ProviderState: Equatable, Identifiable, Sendable {
    public struct Report: Sendable { var source, state: String, seen: Int; public init(source: String, state: String, seen: Int) { self.source = source; self.state = state; self.seen = seen } }
    public var id: String { source }
    public var source: String, sessions: Int, struggling: Int
    public var trouble: Bool { struggling >= 2 }
    /// A failed tool is not the provider's doing, so only throttling and retries count.
    public static func of(_ rows: [Report], now: Int) -> [ProviderState] {
        let live = rows.filter { (now - 900...now + 60).contains($0.seen) && !["closed", "done", "unknown"].contains($0.state) && ["Claude", "Codex", "Amplifier"].contains($0.source) }
        return Dictionary(grouping: live, by: \.source).map { s, r in ProviderState(source: s, sessions: r.count, struggling: r.filter { ["limited", "retry"].contains($0.state) }.count) }
            .sorted { ($0.struggling, $1.source) > ($1.struggling, $0.source) }
    }
    public var words: String {
        if trouble { return "\(struggling) of \(sessions) sessions are throttled or retrying at once. That points to the provider or your limit, not to one session." }
        if struggling == 1 { return sessions == 1 ? "Its only session is throttled or retrying. One session can\u{2019}t tell a provider problem from its own." : "1 of \(sessions) sessions is throttled or retrying. The others are fine, so it is probably that session." }
        return sessions == 1 ? "1 session, no throttling or retries reported." : "\(sessions) sessions, no throttling or retries reported."
    }
}

/// One session over a stretch of the record: what it got done, and what held it up.
public struct SessionStory: Equatable, Identifiable, Sendable {
    public var id: String, name: String, from: Int, to: Int
    public var turns = 0, failures = 0, waits = 0, waited = 0, tokens = 0, peakMB: Int?, last = ""
    /// The record has one look a minute, so what came and went between two looks isn't counted.
    public static func all(_ moments: [SessionMoment]) -> [SessionStory] {
        var out: [String: SessionStory] = [:], before: [String: (t: Int, note: SessionNote)] = [:]
        for m in moments { for n in m.x where !SessionNote.runtimes.contains(n.s) {
            var s = out[n.i] ?? SessionStory(id: n.i, name: n.name, from: m.t, to: m.t); let was = before[n.i], near = was.map { m.t - $0.t <= 150 } ?? false
            s.name = n.name; s.to = m.t; s.last = n.e; if let mb = n.mb { s.peakMB = max(s.peakMB ?? 0, mb) }
            let new = !near || was!.note.e != n.e
            if n.e == "done", new { s.turns += 1 }
            if ["failure", "retry", "limited"].contains(n.e), new { s.failures += 1 }
            if n.e == "approval" { if new { s.waits += 1 }; if near, was!.note.e == "approval" { s.waited += m.t - was!.t } }
            if near, let a = was!.note.k, let b = n.k, b > a { s.tokens += b - a }
            out[n.i] = s; before[n.i] = (m.t, n)
        } }
        return out.values.sorted { ($0.to, $1.id) > ($1.to, $0.id) }
    }
    public var words: String {
        var w: [String] = []
        if turns > 0 { w.append(turns == 1 ? "1 turn finished" : "\(turns) turns finished") }
        if waits > 0 { w.append(waited >= 60 ? "waited \(Insight.span(waited)) for you" : "asked for approval") }
        if failures > 0 { w.append(failures == 1 ? "1 failure or retry" : "\(failures) failures or retries") }
        if tokens > 0 { w.append("\(SessionNote.short(tokens)) tokens") }
        if let peakMB { w.append("up to \(Words.size(UInt64(peakMB) << 20))") }
        let s = w.isEmpty ? "seen, nothing finished" : w.joined(separator: ", "); return s.prefix(1).uppercased() + s.dropFirst()
    }
    /// The whole stretch in a sentence or two.
    public static func summary(_ all: [SessionStory], limits: [LimitStory] = [], helpers: Int, crashes: Int) -> String {
        guard !all.isEmpty || crashes > 0 || helpers > 0 else { return "No agent session reported in this time." }
        var w: [String] = []; let turns = all.reduce(0) { $0 + $1.turns }, blocked = all.filter { $0.waited >= 600 }, failed = all.filter { $0.failures > 0 }.count
        if !all.isEmpty { w.append((all.count == 1 ? "1 session worked" : "\(all.count) sessions worked") + (turns == 0 ? "" : " and finished \(turns == 1 ? "1 turn" : "\(turns) turns")") + ".") }
        if let worst = blocked.max(by: { $0.waited < $1.waited }) { w.append(blocked.count == 1 ? "\(worst.name) waited \(Insight.span(worst.waited)) for you." : "\(blocked.count) waited for you, \(worst.name) the longest at \(Insight.span(worst.waited)).") }
        let ran = limits.filter { $0.full != nil }
        if ran.count == 1 { let t = PlanLimit.term(ran[0].minutes); w.append("The \(ran[0].source) \(t.prefix(1).lowercased() + t.dropFirst()) was used up.") } else if ran.count > 1 { w.append("Subscription limits were used up \(ran.count) times.") }
        if failed > 0 { w.append(failed == 1 ? "1 reported failures or retries." : "\(failed) reported failures or retries.") }
        if helpers > 0 { w.append(helpers == 1 ? "1 helper is still running after its agent closed." : "\(helpers) helpers are still running after their agents closed.") }
        if crashes > 0 { w.append(crashes == 1 ? "1 crash was recorded." : "\(crashes) crashes were recorded.") }
        return w.joined(separator: " ")
    }
}

/// One subscription limit over a stretch of the record: when it was used up and starts again, or how close it came.
public struct LimitStory: Equatable, Identifiable, Sendable {
    public var id: String { "\(source)/\(minutes)/\(from)" }
    public var source: String, minutes: Int, peak = 0, full: Int? = nil, resets: Int? = nil, from: Int, to: Int
    public var held = 0                    // sessions of that client that said they were rate limited meanwhile
    /// Every time a limit was used up, the newest first. Then the highest point of each one that wasn't.
    public static func all(_ moments: [SessionMoment]) -> [LimitStory] {
        var v: [LimitStory] = []
        for m in moments { for k in m.l ?? [] {
            let same: (LimitStory) -> Bool = { c in
                if let a = c.resets, let b = k.r { return a > m.t && abs(a - b) <= 600 }
                return c.resets == nil && k.r == nil && k.u + 20 >= c.peak
            }
            var i = v.lastIndex { $0.source == k.s && $0.minutes == k.m ?? 0 }
            if let j = i, !same(v[j]) { i = nil }
            let at = i ?? v.count; if i == nil { v.append(LimitStory(source: k.s, minutes: k.m ?? 0, resets: k.r, from: m.t, to: m.t)) }
            v[at].peak = max(v[at].peak, k.u); v[at].resets = k.r; v[at].to = m.t; if k.u >= 100, v[at].full == nil { v[at].full = m.t }
        } }
        for i in v.indices { guard let full = v[i].full else { continue }
            let span = (full - 600)...max(full, v[i].resets ?? v[i].to), client = v[i].source.components(separatedBy: " · ")[0]; var who = Set<String>()
            for m in moments where span.contains(m.t) { for n in m.x where n.e == "limited" && n.s == client { who.insert(n.i) } }
            v[i].held = who.count
        }
        func key(_ s: LimitStory) -> String { "\(s.source)/\(s.minutes)" }
        let ran = v.filter { $0.full != nil }.sorted { ($0.full!, $1.id) > ($1.full!, $0.id) }, names = Set(ran.map(key))
        let rest = Dictionary(grouping: v.filter { !names.contains(key($0)) }, by: key).values.compactMap { $0.max { $0.peak < $1.peak } }.sorted { ($0.peak, $1.id) > ($1.peak, $0.id) }
        return ran + rest
    }
    public var title: String { "\(source) · \(PlanLimit.term(minutes))" }
    /// `clock` writes a time the way the window does.
    public func words(now: Int, clock: (Int) -> String) -> String {
        guard let full else { return "Highest recorded use was \(peak)%." }
        var w = "Used up by \(clock(full))."
        if let r = resets { w += " \(r <= now ? "Started again" : "Starts again") at \(clock(r))." }
        if held > 0 { w += held == 1 ? " 1 session was rate limited meanwhile." : " \(held) sessions were rate limited meanwhile." }
        return w
    }
}

/// A stretch when the computer was short of memory or flat out, and the session that changed most just before.
public struct Slowdown: Equatable, Identifiable, Sendable {
    public var id: Int { from }
    public var from: Int, to: Int, memory: Bool, title: String, detail: String, session: String?
    static let before = 600
    public static func find(_ samples: [Sample], _ moments: [SessionMoment], most: Int = 5) -> [Slowdown] {
        let v = samples.filter { $0.e == nil }; var out: [Slowdown] = []
        func stretches(_ hot: (Sample) -> Bool, _ least: Int) -> [(from: Int, to: Int)] {
            var r: [(from: Int, to: Int)] = [], open = false
            for s in v {        // a calm reading ends it. Only missing ones are bridged
                guard hot(s) else { open = false; continue }
                if open, let l = r.last, s.t - l.to <= 180 { r[r.count - 1].to = s.t } else { r.append((s.t, s.t)) }
                open = true
            }
            return r.filter { $0.to - $0.from >= least }
        }
        let low = stretches({ $0.m >= 85 || $0.p >= 2 }, 30)
        let busy = stretches({ $0.c >= 90 }, 120).filter { b in !low.contains { $0.from <= b.to && b.from <= $0.to } }
        for (list, memory) in [(low, true), (busy, false)] { for (a, b) in list {
            let (text, who) = cause(a, b, v, moments)
            out.append(Slowdown(from: a, to: b, memory: memory, title: (memory ? "Memory ran low for " : "The processor was flat out for ") + Insight.span(max(60, b - a)), detail: text, session: who))
        } }
        return Array(out.sorted { $0.from > $1.from }.prefix(most))
    }
    /// Growth is measured, but that it was the reason is not, so the words never claim it.
    private static func cause(_ a: Int, _ b: Int, _ v: [Sample], _ moments: [SessionMoment]) -> (String, String?) {
        func at(_ t: Int) -> [SessionNote] { SessionMoment.at(Date(timeIntervalSince1970: Double(t)), moments) }
        let then = Dictionary(at(a - before).map { ($0.i, $0) }, uniquingKeysWith: { x, _ in x }), top = min(b, a + 120)
        var grown: (note: SessionNote, by: Int, new: Bool)?
        for n in at(top) {
            guard let mb = n.mb else { continue }
            let old = then[n.i]?.mb, by = mb - (old ?? 0)
            if by > (grown?.by ?? 0) { grown = (n, by, old == nil) }
        }
        if let g = grown, g.by >= 256 {
            let doing = g.note.e == "tool" ? ", while running a tool" : g.note.e == "approval" ? ", while waiting for approval" : "", size = Words.size(UInt64(g.by) << 20)
            return ("\(g.note.name) changed most in the ten minutes before: " + (g.new ? "it appeared, with \(size)" : "up \(size)") + doing + ".", g.note.i)
        }
        let now = v.last { $0.a != nil && $0.t <= top }?.a ?? [:], old = v.last { $0.a != nil && $0.t <= a - before && $0.t > a - before - 900 }?.a
        if let old {
            var app = "", by = 0
            for (n, mb) in now.sorted(by: { $0.key < $1.key }) { let d = mb - (old[n] ?? 0); if d > by { app = n; by = d } }
            if by >= 256 { return ("No session stood out. The app \(app) grew by \(Words.size(UInt64(by) << 20)) in the ten minutes before.", nil) }
        }
        return ("Nothing in the record grew much in the ten minutes before.", nil)
    }
}

/// A program and what started it, for the views that trace work back to a session.
public struct Running: Equatable, Sendable {
    public var pid, ppid: Int32, name: String, bytes: UInt64, start: UInt64, args: [String]
    public init(pid: Int32, ppid: Int32, name: String, bytes: UInt64, start: UInt64 = 0, args: [String] = []) { self.pid = pid; self.ppid = ppid; self.name = name; self.bytes = bytes; self.start = start; self.args = args }
}

/// What one session started, gathered by program.
public struct WorkerTree: Equatable, Identifiable, Sendable {
    public struct Kind: Equatable, Identifiable, Sendable { public var id: String { name }; public var name: String, count: Int, mb: Int; public init(name: String, count: Int, mb: Int) { self.name = name; self.count = count; self.mb = mb } }
    public var id: Int32 { pid }
    public var pid: Int32, name: String, ownMB: Int, kinds: [Kind], grewMB: Int?
    public init(pid: Int32, name: String, ownMB: Int, kinds: [Kind], grewMB: Int?) { self.pid = pid; self.name = name; self.ownMB = ownMB; self.kinds = kinds; self.grewMB = grewMB }
    public var totalMB: Int { ownMB + kinds.reduce(0) { $0 + $1.mb } }
    /// Which session a program came from: the nearest one above it.
    public static func root(of pid: Int32, _ roots: Set<Int32>, _ by: [Int32: Running]) -> Int32? {
        var at = pid, n = 0
        while n < 64 { if roots.contains(at) { return at }; guard let p = by[at], let up = by[p.ppid], up.pid != at, up.start <= p.start || p.start == 0 else { return nil }; at = up.pid; n += 1 }
        return nil
    }
    /// `before` is each session's total some minutes ago.
    public static func of(_ sessions: [(pid: Int32, name: String)], _ all: [Running], before: [Int32: Int] = [:]) -> [WorkerTree] {
        let by = Dictionary(all.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a }), roots = Set(sessions.map(\.pid)); var kids: [Int32: [Running]] = [:]
        for t in all where !roots.contains(t.pid) { if let r = root(of: t.pid, roots, by) { kids[r, default: []].append(t) } }
        var seen = Set<Int32>()
        return sessions.compactMap { s -> WorkerTree? in
            guard let me = by[s.pid], seen.insert(s.pid).inserted else { return nil }; let names = sessions.filter { $0.pid == s.pid }.map(\.name)
            let kinds = Dictionary(grouping: kids[s.pid] ?? [], by: \.name).map { Kind(name: $0.key, count: $0.value.count, mb: Int($0.value.reduce(0) { $0 + $1.bytes } >> 20)) }.sorted { ($0.mb, $1.name) > ($1.mb, $0.name) }
            var w = WorkerTree(pid: s.pid, name: names.count > 1 ? "\(names[0]) and \(names.count - 1) more" : names[0], ownMB: Int(me.bytes >> 20), kinds: kinds, grewMB: nil)
            w.grewMB = before[s.pid].map { w.totalMB - $0 }; return w
        }.sorted { ($0.totalMB, $1.pid) > ($1.totalMB, $0.pid) }
    }
}

/// A tool server that several sessions each started for themselves.
public struct ToolServer: Equatable, Identifiable, Sendable {
    public var id: String { name }
    public var name: String, copies: Int, mb: Int, spareMB: Int, users: [String]
    public init(name: String, copies: Int, mb: Int, spareMB: Int, users: [String]) { self.name = name; self.copies = copies; self.mb = mb; self.spareMB = spareMB; self.users = users }
    public var words: String {
        if copies == 1 { return "1 copy" }
        return "\(copies) copies" + (spareMB > 0 ? ", about \(Words.size(UInt64(spareMB) << 20)) more than one would need" : "")
    }
    /// The package or script a command runs, if it says it is an MCP server. Anything that could hold a secret is passed over, and nothing else of the command is kept.
    public static func name(_ args: [String]) -> String? {
        for (i, a) in args.prefix(12).enumerated() {
            if a.hasPrefix("--mcp"), !a.contains("="), i > 0, let exe = args.first { return plain((exe as NSString).lastPathComponent) }
            guard !a.hasPrefix("-"), a.utf8.count <= 400, !a.contains("="), !a.contains("://"), !a.contains(" ") else { continue }
            var n = a.replacingOccurrences(of: "\\", with: "/")
            if let r = n.range(of: "/node_modules/", options: .backwards) { let p = n[r.upperBound...].split(separator: "/"); guard let f = p.first else { continue }; n = f == ".bin" || f.hasPrefix("@") ? p.dropFirst(f == ".bin" ? 1 : 0).prefix(f == ".bin" ? 1 : 2).joined(separator: "/") : String(f) }
            else if !n.hasPrefix("@") { n = (n as NSString).lastPathComponent }
            let l = n.lowercased(); guard l.contains("mcp") || l.contains("modelcontextprotocol") else { continue }
            for e in [".js", ".mjs", ".cjs", ".py", ".ts", ".exe"] where l.hasSuffix(e) { n = String(n.dropLast(e.count)) }
            if let v = n.dropFirst().firstIndex(of: "@") { n = String(n[..<v]) }          // a version
            return plain(n)
        }
        return nil
    }
    private static func plain(_ s: String) -> String? { let k = String(s.unicodeScalars.filter { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "@/_.-".unicodeScalars.contains($0)) }.prefix(60).map(Character.init)); return k.isEmpty ? nil : k }
    public static func find(_ all: [Running], sessions: [(pid: Int32, name: String)]) -> [ToolServer] {
        let by = Dictionary(all.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a }), named = all.reduce(into: [Int32: String]()) { if let n = name($1.args) { $0[$1.pid] = n } }, roots = Set(sessions.map(\.pid))
        // npx starts node, which starts the server. All of that is one copy.
        var heads: [Int32: UInt64] = [:]
        func head(_ pid: Int32) -> Int32? {
            var at = pid, found: Int32? = named[pid] == nil ? nil : pid, n = 0
            while n < 64, let p = by[at], let up = by[p.ppid], up.pid != at, !roots.contains(at) { at = up.pid; n += 1; if let x = named[at], found == nil || named[found!] == x { found = at } }
            return found
        }
        for t in all where !roots.contains(t.pid) { if let h = head(t.pid) { heads[h, default: 0] += t.bytes } }
        return Dictionary(grouping: heads.keys) { named[$0]! }.map { n, pids in
            let mb = pids.map { Int(heads[$0]! >> 20) }, who = Set(pids.compactMap { WorkerTree.root(of: $0, roots, by) }.compactMap { r in sessions.first { $0.pid == r }?.name }).sorted()
            return ToolServer(name: n, copies: pids.count, mb: mb.reduce(0, +), spareMB: pids.count > 1 ? mb.reduce(0, +) - mb.max()! : 0, users: who)
        }.sorted { ($0.spareMB, $0.mb, $1.name) > ($1.spareMB, $1.mb, $0.name) }
    }
}

/// A port something is listening on.
public struct OpenPort: Equatable, Identifiable, Sendable {
    public struct Owner: Equatable, Sendable { public var pid: Int32, name: String, address: String; public init(pid: Int32, name: String, address: String) { self.pid = pid; self.name = name; self.address = address } }
    public var id: Int { port }
    public var port: Int, owners: [Owner]
    public init(port: Int, owners: [Owner]) { self.port = port; self.owners = owners }
    /// Two programs on one port: one has it on every address and the other on a single one, so which of them answers depends on how it is asked.
    public var clash: Bool { Set(owners.map(\.pid)).count > 1 }
    public var words: String {
        let names = owners.reduce(into: [String]()) { let s = "\($1.name) (\($1.pid))"; if !$0.contains(s) { $0.append(s) } }
        return names.joined(separator: " and ") + (owners.allSatisfy { ["127.0.0.1", "[::1]", "::1", "localhost"].contains($0.address) } ? ", this computer only" : "")
    }
    /// From `lsof -F pcn`: p is a process, c its name, n an address.
    public static func parse(_ text: String) -> [OpenPort] {
        var pid: Int32 = 0, name = "", all: [Int: [Owner]] = [:]
        for l in text.split(separator: "\n") { let rest = String(l.dropFirst())
            switch l.first {
            case "p": pid = Int32(rest) ?? 0; name = ""
            case "c": name = rest
            case "n": guard pid > 0, let c = rest.lastIndex(of: ":"), let port = Int(rest[rest.index(after: c)...]), (1...65_535).contains(port) else { continue }
                let o = Owner(pid: pid, name: name, address: String(rest[..<c])); if !(all[port] ?? []).contains(o) { all[port, default: []].append(o) }
            default: break
            }
        }
        return from(all)
    }
    public static func from(_ all: [Int: [Owner]]) -> [OpenPort] { all.map { OpenPort(port: $0.key, owners: $0.value) }.sorted { ($0.clash ? 0 : 1, $0.port) < ($1.clash ? 0 : 1, $1.port) } }
}

/// Something only one can use well at a time, who has it, and who asked for it.
public struct SharedTool: Equatable, Identifiable, Sendable {
    public struct User: Equatable, Sendable { public var name: String, session: String?, share: Int?; public init(name: String, session: String? = nil, share: Int? = nil) { self.name = name; self.session = session; self.share = share } }
    public var id: String { name }
    public var name: String, users: [User], holders: [String], waiting: [String]
    public init(name: String, users: [User], holders: [String] = [], waiting: [String] = []) { self.name = name; self.users = users; self.holders = holders; self.waiting = waiting }
    /// Using it without having asked, while someone else asked or waits.
    public var outside: Bool { !users.isEmpty && (!waiting.isEmpty || !holders.isEmpty) && users.contains { u in !holders.contains { h in u.name == h || (u.session?.contains(h) ?? false) || h.lowercased().contains((u.session ?? u.name).components(separatedBy: " · ").last!.lowercased()) } } }
    public var words: String {
        let using = users.map { u in (u.session.map { "\(u.name), started by \($0)" } ?? u.name) + (u.share.map { " (\($0)%)" } ?? "") }
        var s = users.isEmpty ? "Nothing is using it." : "In use: " + using.joined(separator: "; ") + "."
        if !holders.isEmpty { s += " Reserved by \(Words.list(holders))." } else if !users.isEmpty { s += " Nobody reserved it." }
        if !waiting.isEmpty { s += " \(Words.list(waiting)) \(waiting.count == 1 ? "is" : "are") waiting." }
        return s
    }
}

/// A folder that tends to fill the disk.
public struct DiskPlace: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable { case build = "Build output", cache = "Caches", log = "Logs", tree = "Worktrees", agent = "Agent records", container = "Containers", model = "Local models" }
    public var id: String { name }
    public var name: String, kind: Kind, mb: Int, was: Int?, since: Int?, note: String?
    public init(name: String, kind: Kind, mb: Int, was: Int? = nil, since: Int? = nil, note: String? = nil) { self.name = name; self.kind = kind; self.mb = mb; self.was = was; self.since = since; self.note = note }
    /// Compared with the last time it was measured.
    public static func compare(_ new: [DiskPlace], _ old: [DiskPlace], at: Int) -> [DiskPlace] {
        new.filter { $0.mb > 0 }.map { n in var n = n; if let o = old.first(where: { $0.id == n.id }) { n.was = o.mb; n.since = at }; return n }.sorted { ($0.mb, $1.name) > ($1.mb, $0.name) }
    }
    public func words(_ now: Int) -> String { change(now) + (note.map { ". " + $0 } ?? "") }
    private func change(_ now: Int) -> String {
        guard let was, let since else { return "First measurement" }
        let d = mb - was; return abs(d) < 10 ? "Unchanged in \(Insight.span(now - since))" : "\(d > 0 ? "Up" : "Down") \(Words.size(UInt64(abs(d)) << 20)) in \(Insight.span(now - since))"
    }
}

public enum Insight {
    /// 45 s, 12 min, 3 h 5 min, 2 days
    public static func span(_ s: Int) -> String {
        let s = max(0, s); if s < 60 { return "\(s) s" }; if s < 3600 { return "\(s / 60) min" }
        if s < 2 * 86_400 { let m = s % 3600 / 60; return m == 0 || s >= 86_400 ? "\(s / 3600) h" : "\(s / 3600) h \(m) min" }; return "\(s / 86_400) days"
    }
    /// The name of a folder, as an adapter saved it. Never a path.
    public static func folder(_ s: String?) -> String? {
        guard let s else { return nil }; let k = String(s.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0) && $0.properties.generalCategory != .format }.prefix(48).map(Character.init)).trimmingCharacters(in: .whitespaces)
        return k.isEmpty || k.contains("/") || k.contains("\\") ? nil : k
    }
}

extension SharedTool {
    /// Who is on the simulator and the graphics processor, and which agent asked for them. `gpu` is each program's share in percent.
    public static func find(_ all: [Running], gpu: [Int32: Double], sessions: [(pid: Int32, name: String)], turns: [AgentTurn]) -> [SharedTool] {
        let by = Dictionary(all.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a }), roots = Set(sessions.map(\.pid))
        func session(_ p: Int32) -> String? { WorkerTree.root(of: p, roots, by).flatMap { r in sessions.first { $0.pid == r }?.name } }
        func asked(_ words: [String], _ s: AgentTurn.State) -> [String] {
            var out: [String] = []
            for t in turns where t.state == s && t.tools.contains(where: { x in words.contains { x.lowercased().contains($0) } }) && !out.contains(t.agent) { out.append(t.agent) }
            return out
        }
        func tool(_ name: String, _ users: [User], _ words: [String]) -> SharedTool {
            var seen: [User] = []; for u in users where !seen.contains(where: { $0.name == u.name && $0.session == u.session }) { seen.append(u) }
            return SharedTool(name: name, users: Array(seen.prefix(3)), holders: asked(words, .running), waiting: asked(words, .waiting))
        }
        let sims = all.filter { ["Simulator", "simctl", "launchd_sim"].contains($0.name) }.sorted { $0.pid < $1.pid }.map { User(name: "Simulator", session: session($0.pid)) }
        let known = sims.contains { $0.session != nil } ? sims.filter { $0.session != nil } : sims
        let draws = gpu.filter { $0.value >= 5 }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.compactMap { p, v in by[p].map { User(name: $0.name, session: session(p), share: Int(min(100, v))) } }
        return [tool("Simulator", known, ["simulator"]), tool("Graphics processor", draws, ["gpu", "graphics"])]
    }
}

/// Which folders are worth measuring. Only names are shown and kept.
public enum DiskPlaces {
    public struct Place: Equatable, Sendable { public var name: String, kind: DiskPlace.Kind, path: String }
    static let builds = ["node_modules", "target", ".build", "build", "dist", ".next", "DerivedData", ".venv", "venv"]
    public static func list(home: String, folders: [String], fm: FileManager = .default) -> [Place] {
        var out: [Place] = [], seen = Set<String>()
        func add(_ name: String, _ kind: DiskPlace.Kind, _ path: String) {
            var d: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &d), d.boolValue, (try? fm.destinationOfSymbolicLink(atPath: path)) == nil, seen.insert(path).inserted else { return }
            out.append(Place(name: out.contains { $0.name == name } ? "\(name) (\(out.count + 1))" : name, kind: kind, path: path))
        }
        add("Xcode build output", .build, home + "/Library/Developer/Xcode/DerivedData"); add("Simulators", .build, home + "/Library/Developer/CoreSimulator")
        add("App caches", .cache, home + "/Library/Caches"); add("Tool caches", .cache, home + "/.cache"); add("npm cache", .cache, home + "/.npm"); add("Cargo downloads", .cache, home + "/.cargo/registry"); add("Gradle cache", .cache, home + "/.gradle/caches")
        add("Colima machines", .container, home + "/.colima"); add("Lima machines", .container, home + "/.lima"); add("Ollama models", .model, home + "/.ollama/models"); add("LM Studio models", .model, home + "/.lmstudio/models")
        add("App logs", .log, home + "/Library/Logs"); add("Claude Code records", .agent, home + "/.claude/projects"); add("Codex records", .agent, home + "/.codex/sessions")
        for f in Set(folders).sorted() {
            guard let root = root(f, home: home, fm) else { continue }; let name = (root as NSString).lastPathComponent
            for b in builds { add("\(name) · \(b)", .build, root + "/" + b) }
            for t in trees(root, fm) where t != root { add("\((t as NSString).lastPathComponent) · worktree of \(name)", .tree, t) }
        }
        return out
    }
    /// The git worktree a folder is in. Never the home folder or anything above it.
    static func root(_ f: String, home: String, _ fm: FileManager) -> String? {
        var p = f; while p.count > 1, p != home, !home.hasPrefix(p + "/") { if fm.fileExists(atPath: p + "/.git") { return p }; p = (p as NSString).deletingLastPathComponent }; return nil
    }
    /// The other worktrees of the same repository, which git lists in its own folder.
    static func trees(_ root: String, _ fm: FileManager) -> [String] {
        var git = root + "/.git", d: ObjCBool = false
        if fm.fileExists(atPath: git, isDirectory: &d), !d.boolValue, let s = try? String(contentsOfFile: git, encoding: .utf8), let r = s.range(of: "gitdir: ") { git = (String(s[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines) as NSString).deletingLastPathComponent; git = (git as NSString).deletingLastPathComponent }
        return ((try? fm.contentsOfDirectory(atPath: git + "/worktrees")) ?? []).sorted().prefix(40).compactMap { n in
            (try? String(contentsOfFile: git + "/worktrees/\(n)/gitdir", encoding: .utf8)).map { ($0.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).deletingLastPathComponent }.flatMap { $0.hasPrefix("/") ? $0 : nil }
        }
    }
}
