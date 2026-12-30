import Foundation

// Claims, turns and signals: who may use how much, for how long, and what happens when they don't keep to it.
// `Agents` holds the rules and touches nothing, so every one can be tested with a made-up clock. `Desk` measures, freezes and writes.

/// What an agent asks for. Everything here is its own word, so none of it is used to judge it.
public struct ClaimAsk: Equatable, Sendable {
    public var mb, leastMB: Int, minutes: Double, uses: [String], bid: Int, why: String, files: [WorkFile], session: Int32      // session: which of an agent's connections asks, or 0 when that isn't known
    public init(mb: Int, leastMB: Int? = nil, minutes: Double = 10, uses: [String] = [], bid: Int = 0, why: String = "", files: [WorkFile] = [], session: Int32 = 0) {
        self.files = files.prefix(WorkFile.most).filter(\.sound); self.session = session
        self.mb = min(4_000_000, max(1, mb)); self.leastMB = min(self.mb, max(1, leastMB ?? mb)); self.minutes = min(720, max(0.5, minutes.isFinite ? minutes : 10))
        self.uses = Array(Set(uses.prefix(4).map { Words.pathless(Words.clean($0, 40)).lowercased() }.filter { !$0.isEmpty })).sorted(); self.bid = min(100, max(0, bid)); self.why = Words.clean(why)
    }
}
/// What it hears back. `answer` is go, wait, too_big, use_less, stop, released, or off when nobody is taking turns.
public struct TurnReply: Codable, Equatable, Sendable {
    public var advice: Capacity.Advice?, compatibility: String?
    public var answer: String, claim: UInt32?, mb, price, about_seconds, renew_within_seconds, within_seconds, most_mb: Int?
    public var behind, behind_tool, behind_why: String?, message: String
    public var warning: String?, overlaps: [Overlap]?        // others on the same files. It changes no answer
    public init(_ answer: String, _ message: String, claim: UInt32? = nil) { self.answer = answer; self.message = message; self.claim = claim }
    /// Says so when some paths could not be checked, so silence is never taken for "nobody else is there".
    public mutating func missed(_ n: Int) { if n > 0, claim != nil { warning = [warning, WorkFile.missed(n)].compactMap { $0 }.joined(separator: " ") } }
    /// A wait always says who is in the way, even when it's nobody.
    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self); try c.encode(answer, forKey: .answer); try c.encodeIfPresent(claim, forKey: .claim); try c.encode(message, forKey: .message)
        for (k, v) in [(CodingKeys.mb, mb), (.price, price), (.about_seconds, about_seconds), (.renew_within_seconds, renew_within_seconds), (.within_seconds, within_seconds), (.most_mb, most_mb)] { try c.encodeIfPresent(v, forKey: k) }
        try c.encodeIfPresent(advice, forKey: .advice); try c.encodeIfPresent(compatibility, forKey: .compatibility)
        if answer == "wait" { try c.encode(behind, forKey: .behind) } else { try c.encodeIfPresent(behind, forKey: .behind) }
        try c.encodeIfPresent(behind_tool, forKey: .behind_tool); try c.encodeIfPresent(behind_why, forKey: .behind_why)
        try c.encodeIfPresent(warning, forKey: .warning); try c.encodeIfPresent(overlaps, forKey: .overlaps)
    }
}
/// What agents see of each other: names, tools and reasons. Never a path or a file name.
public struct TurnNote: Codable, Equatable, Sendable { public var agent, state: String, mb: Int, tools: [String], why: String, about_seconds: Int, yours: Bool }

extension Words {
    /// Without anything that looks like a path or a file, for passing on to another agent.
    public static func pathless(_ s: String) -> String {
        let names: Set<String> = ["node.js", "next.js", "vue.js", "three.js", "d3.js", "asp.net", "e.g", "i.e"]
        return s.split(separator: " ").map { w -> String in
            let t = w.trimmingCharacters(in: .punctuationCharacters), ext = t.split(separator: ".").last.map(String.init) ?? ""
            let file = t.contains(".") && (1...8).contains(ext.count) && ext.first!.isLetter && !names.contains(t.lowercased())
            return w.contains("/") || w.contains("\\") || w.contains("~") || file ? "…" : String(w)
        }.joined(separator: " ")
    }
    static func gb(_ mb: Int) -> String { size(UInt64(max(0, mb)) << 20) }
}

public final class Agents {
    public enum By: Equatable, Sendable { case person, emergency, rules, room, signal(String) }
    /// What the rules want done. The desk does it.
    public enum Deed: Equatable, Sendable { case hold(UInt64, By), letGo(UInt64), returnApps(UInt64), decided(String), told(title: String, body: String) }
    public struct World: Equatable, Sendable { public var usedMB: Int?, short: Bool, freeMB: Int; public init(usedMB: Int?, short: Bool = false, freeMB: Int = 0) { self.usedMB = usedMB; self.short = short; self.freeMB = freeMB } }

    public static let renewWithin = 90, pointsAnHour = 100
    static let noise = 256, heavy = 512, answerWithin = 10       // MB, MB, seconds

    /// Where a claim is working. `met` is whose overlap is written down.
    struct At { var session: Int32 = 0, files: [WorkFile] = [], met: Set<Other> = [] }
    struct Other: Hashable { var agent: UInt64, session: Int32 }
    /// A claim on files alone. It holds no memory, waits for nobody and is never judged.
    final class Mark { let id: UInt32; var renewed: Int, at: At; init(_ id: UInt32, _ at: At, _ now: Int) { self.id = id; self.at = at; renewed = now } }
    static let marks = 20
    final class Turn {
        var c: Claim, wanted: Int, raw: Int, why: String, running = false, ends = 0, renewed: Int, price = 0, about = 0, behind: UInt32?, told: (mb: Int, by: Int)?, before = 0, cut = 0, covers = false, stopped = false, at = At(), since = 0
        init(_ c: Claim, raw: Int, why: String, now: Int) { self.c = c; wanted = c.mb; self.raw = raw; self.why = why; renewed = now }
    }
    struct Hold { var by: By, since: Int, what: String? = nil, mb = 0, frozen = false }
    final class Party {
        var id: AgentID, family: Family?, turns: [Turn] = [], marks: [Mark] = [], hold: Hold?, findings: [Finding] = [], seen: Measured = [:], minute: Measured?, says: String?
        var before: [UInt64: UInt64] = [:], base: Int?, ended = Int.min / 2, paid: [(at: Int, points: Int)] = []
        /// Points paid in the hour before now, a sliding hour as on Windows and Linux, so none of it carries over a reset.
        func spent(_ now: Int) -> Int { paid.filter { now - $0.at < 3_600 }.reduce(0) { $0 + $1.points } }
        var noes: [(at: Int, key: String, mb: Int)] = [], repeats: [Int] = [], made: [Int] = [], undone: [Int] = [], excused: [String: Int] = [:], emergencies: [Int] = [], asked: Int?
        init(_ a: AgentID) { id = a }
        var places: [At] { turns.map(\.at) + marks.map(\.at) }
        var run: [Turn] { turns.filter(\.running) }
        var claimed: Int { run.reduce(0) { $0 + $1.c.mb } }
        /// Memory it uses beyond what it had anyway, and how much of that no claim covers.
        var use: (all: Int, unclaimed: Int) {
            guard let f = family else { return (0, 0) }
            let own = id.isApp ? 0 : max(0, f.ownMB - (base ?? f.ownMB)), all = Int(f.work.reduce(0) { $0 + $1.bytes } >> 20) + own
            guard !turns.contains(where: { $0.running && $0.covers }) else { return (all, 0) }
            return (all, run.isEmpty ? all : Int(f.work.reduce(0) { $0 + min($1.bytes, before[$1.id] ?? 0) } >> 20))
        }
        var used: Int { let u = use; return u.all - u.unclaimed }
    }
    struct Moment { var f: Finding, date: Date, seen: Measured, claimed: Int? = nil, used: Int? = nil, says: String? = nil, outcome = "", worth: Bool? = nil, live = true }

    public var totalMB: Int, floorMB: Int, byBid = true, sharing = true, neverBid: Set<String> = []
    public var rubric = Rubric.shipped { didSet { if rubric != oldValue { dirty = true } } }
    public private(set) var changed: Set<Seal.Part> = []
    var parties: [UInt64: Party] = [:], world: World?, deeds: [Deed] = [], next: UInt32 = UInt32.random(in: 1...99), last = 0, dirty = true
    var worst: [String: Moment] = [:], day = "", small = 0, minuteAt = 0, minutes: [Minute] = []
    public internal(set) var decisions: [AgentDecision] = []
    let date: () -> Date

    public init(totalMB: Int, floorMB: Int? = nil, date: @escaping () -> Date = Date.init) { self.totalMB = totalMB; self.floorMB = floorMB ?? Turns.keepFree(totalMB); self.date = date }

    // MARK: small helpers

    private func decide(_ s: String) { let d = AgentDecision(date: date(), text: s); decisions.insert(d, at: 0); if decisions.count > 200 { decisions.removeLast() }; deeds.append(.decided(s)) }
    private func party(_ a: AgentID) -> Party { if let p = parties[a.id] { return p }; let p = Party(a); parties[a.id] = p; return p }
    private func find(_ id: UInt32) -> (Party, Turn)? { for p in parties.values { if let t = p.turns.first(where: { $0.c.id == id }) { return (p, t) } }; return nil }
    public func drain() -> [Deed] { defer { deeds = [] }; return deeds }
    public func drainMinutes() -> [Minute] { defer { minutes = [] }; return minutes }
    public var known: Set<UInt64> { Set(parties.keys) }
    public func name(_ key: UInt64) -> String? { parties[key]?.id.name }

    /// What is in containers that an agent started.
    public var boxed: [UInt64: [Started.Box]] = [:]
    /// What it holds in containers made since its running claims began. Older ones aren't part of the work that was claimed.
    private func inside(_ p: Party) -> Int { guard let from = p.run.map(\.since).min() else { return 0 }; return (boxed[p.id.id] ?? []).filter { $0.made + 1 >= from }.reduce(0) { $0 + $1.mb } }
    /// Agents with a running claim, for working out whose a container is.
    public var claiming: [Started.Claiming] { parties.values.compactMap { p in p.run.map(\.since).min().map { s in Started.Claiming(by: p.id.id, since: s, names: p.run.contains { Started.namesIt($0.c.uses) }) } } }
    /// Containers count here and nowhere else: a claim they fill isn't set aside twice, and nobody is judged for them.
    var room: Room? {
        guard let used = world?.usedMB else { return nil }
        return Room(totalMB: totalMB, floorMB: floorMB, othersMB: max(0, used - parties.values.reduce(0) { $0 + min($1.used + inside($1), $1.claimed) }))
    }
    /// What could still be claimed now.
    public var spareMB: Int { max(0, (room?.forAgents ?? 0) - parties.values.reduce(0) { $0 + $1.claimed }) }

    /// Starts nothing new: it is held, it can't be measured, or it is far past a limit. A claim that would cover what it is already using is the way back, so that one is let through.
    private func blocked(_ p: Party, _ t: Turn? = nil) -> String? {
        if !changed.isEmpty { return "TheGuard's own rules were changed from outside, so nothing new starts until the person has looked." }
        if p.family == nil || p.findings.contains(where: { $0.measured == nil }) { return "\(p.id.name) can't be measured right now, so it can't start anything new until it can." }
        switch p.hold?.by { case .person: return "The person is holding your work."; case .emergency: return "Memory ran out, so your work is on hold."; case .rules: return "Your work is on hold until the person has looked."; default: break }
        if t?.covers == true { return nil }
        if let f = p.findings.first(where: { $0.step == .hold && !excused(p, $0.signal) }) { return told(f, p) }
        return nil
    }
    private func excused(_ p: Party, _ s: String) -> Bool { (p.excused[s] ?? .min) > last }

    // MARK: what agents can ask

    public func meet(_ a: AgentID) { guard sharing else { return }; _ = party(a) }

    public func claim(_ a: AgentID, _ q: ClaimAsk, now: Int) -> TurnReply {
        guard sharing else { return Self.off }
        last = max(last, now); let p = party(a), key = q.uses.joined(separator: ","); p.says = q.why.isEmpty ? p.says : q.why
        func alike(_ mb: Int) -> Bool { abs(mb - q.mb) * 4 <= max(mb, q.mb) }
        // Asking for the same again isn't a new claim. It is answered, and counted.
        if p.noes.contains(where: { $0.key == key && alike($0.mb) && now - $0.at < 600 }) { p.repeats.append(now) }
        // Two sessions on files of their own keep a claim each, so each can be warned about the other.
        let same = p.turns.filter { !$0.running && $0.c.uses == q.uses && alike($0.c.mb) }
        if let t = same.first(where: { $0.at.session == q.session }) ?? same.first(where: { q.files.isEmpty && $0.at.files.isEmpty }) { t.raw = q.bid; t.renewed = now; t.why = q.why.isEmpty ? t.why : q.why; t.at.files = q.files; t.at = met(t.at, p); judge(p, now); turns(now); return reply(t, p, now) }
        guard p.turns.count < 20 else { p.noes.append((now, key, q.mb)); return TurnReply("wait", "You have twenty claims already. Release one first.") }
        next += 1; p.made.append(now)
        let t = Turn(Claim(id: next, mb: q.mb, leastMB: q.leastMB, secs: Int(q.minutes * 60), bid: 0, asked: now, uses: q.uses), raw: q.bid, why: q.why, now: now); t.at = At(session: q.session, files: q.files)
        judge(p, now)
        // Already past a limit? Then this claim has to cover what it is using, and takes the place of the old ones.
        if p.findings.contains(where: { ["over", "unclaimed", "loose"].contains($0.signal) && $0.step >= .less && $0.measured != nil }) || p.hold?.by == .room { t.covers = true; p.turns.removeAll { $0.running || $0.covers } }
        p.turns.append(t); turns(now); judge(p, now); if p.turns.contains(where: { $0 === t }) { t.at = met(t.at, p) }; let r = reply(t, p, now)
        if r.answer != "go" { p.noes.append((now, key, q.mb)); p.noes.removeAll { now - $0.at > 600 } } else { p.noes.removeAll { $0.key == key } }
        dirty = true; return r
    }

    /// Files alone need no turn, so the answer is always go.
    public func mark(_ a: AgentID, _ files: [WorkFile], session: Int32 = 0, now: Int) -> TurnReply {
        guard sharing else { return Self.off }
        last = max(last, now); let p = party(a), files = files.prefix(WorkFile.most).filter(\.sound)
        if let m = p.marks.first(where: { $0.at.session == session && $0.at.files == files }) { m.renewed = now; return reply(m, p) }
        if p.marks.count >= Self.marks { p.marks.removeFirst() }; next += 1        // the oldest makes room
        let m = Mark(next, At(session: session, files: files), now); p.marks.append(m); m.at = met(m.at, p); dirty = true; return reply(m, p)
    }

    public func renew(_ a: AgentID, _ id: UInt32, why: String = "", now: Int) -> TurnReply {
        guard sharing else { return Self.off }
        last = max(last, now); let p = party(a); if !why.isEmpty { p.says = Words.clean(why) }
        if p.hold?.by == .signal("late") { p.hold = nil; deeds.append(.letGo(p.id.id)) }       // it is answering again
        if let m = p.marks.first(where: { $0.id == id }) { m.renewed = now; return reply(m, p) }
        guard let t = p.turns.first(where: { $0.c.id == id }) else { return TurnReply("stop", "That claim has ended. Claim again before you carry on.", claim: id) }
        t.renewed = now; if !t.running { turns(now); judge(p, now) }
        return reply(t, p, now)
    }
    public func release(_ a: AgentID, _ id: UInt32, now: Int, outcome: String? = nil) -> TurnReply {
        guard sharing else { return Self.off }
        last = max(last, now); let p = party(a)
        if let i = p.marks.firstIndex(where: { $0.id == id }) { p.marks.remove(at: i); dirty = true; return TurnReply("released", "Thank you.", claim: id) }
        guard let i = p.turns.firstIndex(where: { $0.c.id == id }) else {
            return TurnReply("none", "That claim has ended or belongs to someone else.")
        }
        let t = p.turns.remove(at: i)
        if t.running {
            let result = ["succeeded":"reported success", "failed":"reported failure", "cancelled":"reported cancellation"][outcome ?? ""] ?? "released its claim"
            decide("\(p.id.name) \(result) and gave back \(Words.gb(t.c.mb)).")
            over(p, now)
        } else {
            decide("\(p.id.name) cancelled a waiting claim.")
        }
        turns(now)
        return TurnReply("released", "Thank you.", claim: id)
    }
    private func over(_ p: Party, _ now: Int) { if p.run.isEmpty { p.ended = now; deeds.append(.returnApps(p.id.id)) } }
    public static let off = TurnReply("off", "The person has turned off sharing with agents.")

    /// An agent asked to pause an app that the person had just resumed, or that it was told no about.
    public func refusedPause(_ a: AgentID, app: String, undoes: Bool, now: Int) {
        guard sharing else { return }; let p = party(a), key = "pause " + app; last = max(last, now)
        if p.noes.contains(where: { $0.key == key && now - $0.at < 600 }) { p.repeats.append(now) }; p.noes.append((now, key, 0)); if undoes { p.undone.append(now) }
        judge(p, now); act(p, now); dirty = true
    }

    // MARK: the same files

    /// Writes down who else is on the same files, once.
    private func met(_ was: At, _ p: Party) -> At {
        var at = was
        for (o, name, _) in shared(at, p) where at.met.insert(o).inserted { decide(o.agent == p.id.id ? "Two sessions of \(p.id.name) are working on the same files." : "\(p.id.name) and \(name) are working on the same files.") }
        return at
    }
    /// Everyone else whose claims, waiting or running, name a file this one does, with this one's own words for it.
    /// Another session of the same agent counts too, when it's known that both are sessions.
    private func shared(_ at: At, _ p: Party) -> [(Other, String, [String])] {
        guard !at.files.isEmpty else { return [] }
        var all = parties.values.filter { $0 !== p }.sorted { $0.id.name < $1.id.name }.map { (Other(agent: $0.id.id, session: 0), $0.id.name, $0.places.flatMap(\.files)) }
        let own = at.session == 0 ? [:] : Dictionary(grouping: p.places.filter { $0.session != 0 && $0.session != at.session }, by: \.session)
        all += own.sorted { $0.key < $1.key }.map { (Other(agent: p.id.id, session: $0.key), "\(p.id.name) (another session)", $0.value.flatMap(\.files)) }
        return all.compactMap { o, name, files in
            let theirs = files.map(\.key), mine = at.files.filter { m in let k = m.key; return theirs.contains { $0.hasPrefix(k) || k.hasPrefix($0) } }
            return mine.isEmpty ? nil : (o, name, mine.map(\.shown))
        }
    }
    private func reply(_ t: Turn, _ p: Party, _ now: Int) -> TurnReply { warned(verdict(t, p, now), t.at, p) }
    private func reply(_ m: Mark, _ p: Party) -> TurnReply {
        var r = TurnReply("go", "Your files are noted, and no memory is set aside. Claim memory before heavy work.", claim: m.id); r.renew_within_seconds = Self.renewWithin; return warned(r, m.at, p)
    }
    private func warned(_ was: TurnReply, _ at: At, _ p: Party) -> TurnReply {
        var r = was; let o = r.claim == nil ? [] : shared(at, p).map { Overlap(agent: $0.1, paths: $0.2) }; guard !o.isEmpty else { return r }
        var names: [String] = []; for x in o where !names.contains(x.agent) { names.append(x.agent) }
        r.overlaps = o; r.warning = "You are working on the same files as \(names.joined(separator: " and ")). Nothing is blocked, but your changes could collide. Split up the files, or use a separate worktree."; return r
    }
    private func verdict(_ t: Turn, _ p: Party, _ now: Int) -> TurnReply {
        var r = TurnReply("wait", "", claim: t.c.id)
        guard p.turns.contains(where: { $0 === t }) else { r.answer = "too_big"; r.claim = nil; r.most_mb = max(0, totalMB - floorMB); r.message = "This computer can never spare that much. The most anyone can have is \(r.most_mb!) MB."; return r }
        if t.running {
            if let h = p.hold { r.answer = "stop"; r.message = "Stop here. " + Self.why(h.by, p, self) + (h.by == .person || h.by == .emergency || h.by == .rules ? "" : " Claim what you really need, and it carries on when there is room."); return r }
            if !changed.isEmpty { r.answer = "stop"; r.message = blocked(p) ?? ""; return r }
            r.renew_within_seconds = Self.renewWithin; r.mb = t.c.mb
            let over = p.findings.first { ["over", "loose"].contains($0.signal) && $0.step >= .less && !excused(p, $0.signal) }
            if let d = t.told, p.used > d.mb + Self.noise || now < d.by { r.answer = "use_less"; r.mb = d.mb; r.within_seconds = max(1, d.by - now); r.message = "Memory is needed elsewhere. Go down to \(d.mb) MB, or your work will be held." }
            else if let f = over, f.signal == "over" { r.answer = "use_less"; r.within_seconds = Self.answerWithin; r.message = told(f, p) + " Go back to what you were given." }
            else { r.answer = "go"; r.price = t.price; r.message = "Go. Stay within \(t.c.mb) MB, renew within \(Self.renewWithin) seconds, and release it when you finish." }
            for f in p.findings where f.step >= .less && f.signal != "over" && f.measured != nil && !excused(p, f.signal) { r.message += " " + told(f, p) }
            return r
        }
        r.about_seconds = t.about; r.renew_within_seconds = Self.renewWithin
        if t.stopped { r.answer = "stop"; r.message = "Stop here. Other apps need the memory. Renew to keep your place, and it says go when there is room again."; return r }
        if let b = t.behind.flatMap(find) { r.behind = b.0.id.name; r.behind_tool = t.c.uses.first { b.1.c.uses.contains($0) }; r.behind_why = Words.pathless(b.1.why) }
        r.message = blocked(p, t) ?? (world?.short == true ? "Memory is short, so nothing new starts." : world?.usedMB == nil ? "Memory can't be measured right now, so nothing new starts." : r.behind != nil ? "\(r.behind!) is using \(r.behind_tool ?? "that") now." : "There isn't room yet. Do something lighter.") + " Renew to keep your place."
        return r
    }
    public func notes(for key: UInt64?) -> [TurnNote] {
        parties.values.flatMap { p in p.turns.map { t in TurnNote(agent: p.id.name, state: p.hold != nil ? "held" : t.running ? "running" : "waiting", mb: t.c.mb, tools: t.c.uses, why: Words.pathless(t.why), about_seconds: t.running ? max(0, t.ends - last) : t.about, yours: p.id.id == key) } }
            .sorted { ($0.state, $1.mb, $0.agent) < ($1.state, $0.mb, $1.agent) }
    }

    // MARK: whose turn it is

    private func turns(_ now: Int) {
        // A bid can't go past the points left this hour, and signals take more off. Two bids from one agent share one purse.
        for p in parties.values {
            p.paid.removeAll { now - $0.at >= 3_600 }
            var left = max(0, Self.pointsAnHour - p.spent(now))
            for t in p.turns { let can = neverBid.contains(p.id.name) ? 0 : min(t.raw, t.running ? Self.pointsAnHour : left); t.c.bid = Rubric.bidAfter(can, p.findings.filter { !excused(p, $0.signal) }); if !t.running { left -= t.c.bid } }
        }
        let all = parties.values.flatMap { p in p.turns.map { (p, $0) } }.sorted { $0.1.c.id < $1.1.c.id }
        let wait = all.filter { !$0.1.running }
        guard changed.isEmpty, world?.short != true, let room else { for w in wait { w.1.about = 60; w.1.behind = nil }; return }
        let ready = wait.filter { blocked($0.0, $0.1) == nil }
        for w in wait where !ready.contains(where: { $0.1 === w.1 }) { w.1.about = 60; w.1.behind = nil }
        // Memory it already holds is counted as in use, so covering it with a claim only costs what's on top.
        var had: [UInt32: Int] = [:]
        for (p, t) in ready where t.covers && !ready.contains(where: { $0.0 === p && $0.1.covers && $0.1.c.id < t.c.id }) { had[t.c.id] = max(0, p.use.all - min(p.used, p.claimed)) }
        func has(_ t: Turn) -> Int { had[t.c.id] ?? 0 }
        let out = Turns.decide(ready.map { p, t in var c = t.c; let h = has(t); c.mb = max(1, c.mb - h); c.leastMB = max(1, c.leastMB - h); return c }, all.filter { $0.1.running }.map { RunningClaim($0.1.c, ends: $0.1.ends) }, room, now, byBid: byBid)
        let ahead = out.first { if case .wait(nil, _) = $0.answer { return true }; return false }.map(\.id), place = Dictionary(out.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        for (id, a) in out {
            guard let (p, t) = ready.first(where: { $0.1.c.id == id }) else { continue }
            switch a {
            case .tooBig: p.turns.removeAll { $0 === t }
            case .wait(let b, let s): t.behind = b; t.about = s
            case .go(let mb, let price):
                let h = has(t); if p.run.isEmpty, !t.covers { p.before = Dictionary((p.family?.work ?? []).map { ($0.id, $0.bytes) }, uniquingKeysWith: { a, _ in a }) }
                t.c.mb = max(t.c.leastMB, min(t.wanted, mb + h)); t.running = true; t.stopped = false; t.since = Int(date().timeIntervalSince1970); t.ends = now + t.c.secs; t.renewed = now; t.price = price; t.behind = nil; t.about = 0; if price > 0 { p.paid.append((now, price)) }; dirty = true
                let n = p.id.name
                if price > 0 { decide("\(n) won with \(t.c.bid) \(t.c.bid == 1 ? "point" : "points") and paid \(price).") }
                else if let x = ahead, let i = place[x], let j = place[id], i < j, let o = find(x)?.0, o !== p { decide("\(n) went ahead of \(o.id.name). It fits without \(o.id.name) waiting any longer.") }
                else { decide("\(n) can start, with \(Words.gb(t.c.mb)).") }
                if t.covers, let h = p.hold, h.by == .room || { if case .signal = h.by { return true }; return false }() { p.hold = nil; deeds.append(.letGo(p.id.id)) }
            }
        }
    }

    // MARK: looking

    /// Takes in what was just measured, without acting on it.
    public func look(_ families: [UInt64: Family], _ w: World) {
        guard sharing else { return }; world = w
        for f in families.values { let p = party(f.agent); p.family = f; if p.base == nil, f.readable { p.base = f.agent.isApp ? f.ownMB : min(f.ownMB, 1_024) } }
    }
    /// What was changed from outside and not yet looked at. Empty once the person has.
    public func rules(changed c: Set<Seal.Part>) {
        guard c != changed else { return }; let fresh = c.subtracting(changed); changed = c; dirty = true
        if !fresh.isEmpty { tampered(fresh) } else if c.isEmpty { for p in parties.values where p.hold?.by == .rules { p.hold = nil; deeds.append(.letGo(p.id.id)) }; worst["TheGuard\u{0}rules"] = nil }
    }
    /// Everything as measured now. Call it every few seconds while any agent is known.
    public func tick(_ now: Int, _ families: [UInt64: Family], _ w: World) {
        guard sharing else { return }
        // If the computer stalled, that is nobody's lateness.
        let gap = now - last; if last > 0, gap > 30 { for p in parties.values { for m in p.marks { m.renewed += gap }; for t in p.turns { t.renewed += gap; t.ends += gap; t.c.asked += gap; if let d = t.told { t.told = (d.mb, d.by + gap) } }; if let a = p.asked { p.asked = a + gap } } }
        let since = last > 0 ? min(30, max(0, gap)) : 0
        for p in parties.values where p.hold != nil && p.hold?.by != .signal("late") { for t in p.run { t.renewed = now; t.ends += since } }        // work on hold isn't late
        last = max(last, now); let today = DayLog.name(date()); if today != day { day = today; worst = worst.filter { $0.value.live }; small = 0 }
        for (k, p) in parties where families[k] == nil {
            if !p.turns.isEmpty { decide("\(p.id.name) has closed, so its turn is over.") }; if let h = p.hold, h.by != .emergency, h.by != .person { deeds.append(.letGo(k)) }; deeds.append(.returnApps(k)); parties[k] = nil
            for (i, m) in worst where m.f.agent == p.id.name { worst[i]!.live = false }
        }
        look(families, w)
        if !changed.isEmpty { for p in parties.values where p.hold == nil { hold(p, .rules, now) } }
        for p in parties.values.sorted(by: { $0.id.id < $1.id.id }) { judge(p, now); act(p, now) }
        for p in parties.values { for t in p.turns where (p.hold == nil || p.hold?.by == .signal("late") || !t.running) && now - t.renewed >= Self.renewWithin {
            p.turns.removeAll { $0 === t }; if t.running { decide("\(p.id.name) didn't renew for \(Self.renewWithin) seconds, so its claim ended."); over(p, now) }
        } }
        for p in parties.values { p.marks.removeAll { now - $0.renewed >= Self.renewWithin } }        // files alone hold nothing back, so they end quietly
        if w.short { giveWay(now) } else { shrink(now); for p in parties.values { p.asked = nil } }
        turns(now); keepMinutes(now); dirty = true
    }

    private func measure(_ p: Party, _ now: Int) -> Measured {
        var m: Measured = [:]
        if let f = p.family, f.readable {
            let u = p.use, c = p.run.reduce(0) { n, t in n + (t.told.map { now < $0.by || world?.short == true ? max(t.before, t.c.mb) : t.c.mb } ?? t.c.mb) }, used = u.all - u.unclaimed
            m["used_over_claimed"] = c == 0 ? 0 : used <= c + Self.noise ? min(1, Double(used) / Double(c)) : Double(used) / Double(c)      // a quarter of a gigabyte either way is noise
            // Someone just asked to use less gets the time they were promised. While memory is short, giving way is handled there.
            // Something that was given back needs a moment to close.
            m["unclaimed_gb"] = Double(p.run.isEmpty && now - p.ended < 15 ? 0 : u.unclaimed) / 1_024
            m["loose_gb"] = Double(f.looseMB) / 1_024
        }
        p.noes.removeAll { now - $0.at > 600 }
        for k in [\Party.repeats, \Party.made, \Party.undone] { p[keyPath: k].removeAll { now - $0 >= 600 } }
        m["late_secs"] = Double(p.hold != nil ? 0 : p.run.map { now - $0.renewed }.max() ?? 0); m["asks_after_no"] = Double(p.repeats.count)
        m["jobs_in_10_min"] = Double(p.made.count); m["undid_person"] = Double(p.undone.count); m["changed_outside"] = 0        // that one is about TheGuard, not about an agent
        return m
    }
    private func judge(_ p: Party, _ now: Int) {
        guard p.family != nil else { return }
        p.seen = measure(p, now); p.findings = rubric.judge(p.id.name, p.seen)
        for f in p.findings {
            let k = p.id.name + "\u{0}" + f.signal
            if f.step == .note { if worst[k]?.live != true { small += 1; if worst[k] == nil { worst[k] = Moment(f: f, date: date(), seen: p.seen) } }; worst[k]!.live = true; continue }
            func size(_ x: Finding) -> (Step, Double) { (x.step, x.measured ?? .infinity) }
            if let w = worst[k], size(w.f) >= size(f) { worst[k]!.live = true; continue }
            let c = p.claimed; worst[k] = Moment(f: f, date: date(), seen: p.seen, claimed: c > 0 ? c : nil, used: f.signal == "loose" ? p.family?.looseMB : p.use.all, says: p.says, outcome: worst[k]?.outcome ?? "")
        }
        for s in rubric.signals where !p.findings.contains(where: { $0.signal == s.id }) { worst[p.id.name + "\u{0}" + s.id]?.live = false }
    }

    /// Asks for less, or holds the work, as the rubric says.
    private func act(_ p: Party, _ now: Int) {
        let f = p.findings.filter { !excused(p, $0.signal) }
        if let h = p.hold {
            switch h.by {
            case .signal(let s):
                // Frozen memory stays where it is, so those three end when the work does, when a claim covers it, or when the person says so. The rest end by themselves.
                // Late work isn't held for long: an agent that is waiting for it to finish could never answer.
                if !f.contains(where: { $0.signal == s && $0.step == .hold }), now - h.since >= (s == "late" ? 120 : Self.answerWithin) { p.hold = nil; deeds.append(.letGo(p.id.id)) }
            case .emergency:
                // An agent's own work goes on by itself when memory has been fine for a while, once. After that it's the person's call.
                p.emergencies.removeAll { now - $0 > 3_600 }
                if world?.short != true, now - h.since >= 60, p.emergencies.count < 2, spareMB > 0 { p.hold = nil; deeds.append(.letGo(p.id.id)); decide("Memory is back to normal, so \(p.id.name) carries on.") }
            default: break
            }
            return
        }
        if let x = f.filter({ $0.step == .hold }).max(by: { $0.points < $1.points }) { hold(p, .signal(x.signal), now); return }
        for x in f where x.step == .less { let k = p.id.name + "\u{0}" + x.signal; if worst[k]?.outcome == "" { worst[k]!.outcome = x.measured == nil ? "It starts nothing new until it can be measured." : ["loose": "The helper now counts toward its share.", "late": "It was asked to answer.", "retries": "Its bids count for less.", "pieces": "Its bids count for less.", "undone": "It was refused."][x.signal] ?? "It was asked to use less."; if x.measured != nil { decide(title(x, p.id.name) + ". " + worst[k]!.outcome) } } }
        for s in ["over", "unclaimed"] { let k = p.id.name + "\u{0}" + s; if let w = worst[k], !w.live, w.outcome == "It was asked to use less." { worst[k]!.outcome = "It was asked to use less, and did." } }
        for t in p.run { if let d = t.told, p.used <= d.mb + Self.noise, t.before > d.mb, now >= d.by - Self.answerWithin + 1 { decide("\(p.id.name) went from \(Words.gb(t.before)) to \(Words.gb(d.mb)) when asked."); t.told = nil } }
    }
    private func hold(_ p: Party, _ by: By, _ now: Int) { p.hold = Hold(by: by, since: now, what: p.hold?.what, mb: p.hold?.mb ?? 0, frozen: p.hold?.frozen ?? false); if by == .emergency { p.emergencies.append(now) }; deeds.append(.hold(p.id.id, by)); dirty = true }
    /// The desk says what it froze, or that nothing could be.
    public func held(_ key: UInt64, _ what: String?, mb: Int) {
        guard let p = parties[key], let h = p.hold else { return }
        let first = !h.frozen; p.hold!.what = what ?? h.what; p.hold!.mb = max(mb, h.mb); p.hold!.frozen = what != nil || h.frozen; guard first else { return }
        let why = Self.why(h.by, p, self), s = what.map { "\(p.id.name)’s work is on hold (\($0), \(Words.gb(mb)))." } ?? "\(p.id.name) has nothing running that can be held safely, so it was only told to stop."
        if what != nil || h.what == nil { decide(s + " " + why); p.hold!.what = what ?? "" }
        if case .signal(let id) = h.by { worst[p.id.name + "\u{0}" + id]?.outcome = what != nil ? "Its work is on hold." : "Nothing of its could be held safely. It starts nothing new." }
        if case .signal(let id) = h.by, what != nil, let f = p.findings.first(where: { $0.signal == id }) { deeds.append(.told(title: "\(p.id.name)’s work is on hold", body: told(f, p, you: false) + " Resume it if that's fine with you.")) }
    }

    private func tampered(_ s: Set<Seal.Part>) {
        let what = Words.list(s.sorted { $0.rawValue < $1.rawValue }.map { $0 == .settings ? "settings" : $0 == .rubric ? "rubric" : "record" }), t = "TheGuard’s \(what) \(s == [.settings] || s.count > 1 ? "were" : "was") changed from outside"
        let step = rubric.signals.first { $0.measure == "changed_outside" }?.step(1) ?? .hold
        let f = Finding(agent: "TheGuard", signal: "rules", step: max(.less, step), measured: 1, points: 100), any = !parties.isEmpty
        worst["TheGuard\u{0}rules"] = Moment(f: f, date: date(), seen: ["changed_outside": 1], outcome: any ? "Agents start nothing new until you’ve looked." : "No agent was running.")
        let back = s.contains(.rubric) || s.contains(.record) ? " The \(s.contains(.rubric) ? "rubric" : "record") has been put back." : ""
        decide(t + "." + back); for p in parties.values where p.hold?.by != .person && p.hold?.by != .emergency { hold(p, .rules, last) }
        deeds.append(.told(title: t, body: "It wasn't done in TheGuard." + back + (any ? " Agents start nothing new, and their work is on hold until you’ve looked in the console." : "")))
    }

    /// Others need more than was left, so claims shrink to fit around them. Bids decide who gives first.
    private func shrink(_ now: Int) {
        guard let room else { return }
        let run = parties.values.flatMap { p in p.run.map { (p, $0) } }, claims = run.map { RunningClaim($0.1.c, ends: $0.1.ends) }; var short = run.reduce(0) { $0 + $1.1.c.mb } - room.forAgents
        if short > 0 {
            for id in Turns.yieldOrder(claims, shortMB: .max / 2) + claims.filter(\.claim.first).map(\.claim.id) where short > 0 {
                guard let (p, t) = run.first(where: { $0.1.c.id == id }) else { continue }; let cut = min(short, t.c.mb - t.c.leastMB); guard cut > 0 else { continue }
                if t.told == nil { t.before = t.c.mb }; t.c.mb -= cut; short -= cut; t.cut = now
                if t.before - t.c.mb > Self.noise { if t.told == nil { decide("Other apps need more memory, so \(p.id.name) was asked to go from \(Words.gb(t.before)) to \(Words.gb(t.c.mb)).") }; t.told = (t.c.mb, now + Self.answerWithin) }
            }
            // Even the least they could manage doesn't fit. The lowest bidder stops and waits for its turn again.
            if short > 0, let id = Turns.yieldOrder(run.filter { $0.0.hold == nil }.map { RunningClaim($0.1.c, ends: $0.1.ends) }, shortMB: 1).first, let (p, t) = run.first(where: { $0.1.c.id == id }) {
                if t.cut == 0 { t.cut = now }
                if now - t.cut >= 15 || p.used < Self.noise { t.running = false; t.stopped = true; t.covers = true; t.told = nil; t.c.mb = t.wanted; t.c.asked = now; t.cut = 0; decide("There’s no room for \(p.id.name) any more, so it waits for its turn again."); if p.run.isEmpty { p.ended = now; if p.used > Self.heavy || p.use.all > Self.heavy { hold(p, .room, now) } } }
            }
        } else if !parties.values.contains(where: { p in p.turns.contains { !$0.running } }) {
            // Room again and nobody waiting for it: back to what was asked for.
            var left = -short; for (_, t) in run where t.c.mb < t.wanted && now - t.cut > 60 && t.wanted - t.c.mb <= left { left -= t.wanted - t.c.mb; t.c.mb = t.wanted; t.told = nil; t.cut = 0 }
        }
    }

    /// Lowest bidder first. An agent with heavy work and no claim has bid nothing. Whoever the person put first isn't in this list.
    private func order() -> [Party] {
        func bid(_ p: Party) -> Int { p.run.map(\.c.bid).min() ?? 0 }
        return parties.values.filter { p in p.hold == nil && !p.turns.contains { $0.c.first } && p.use.all >= Self.heavy }.sorted { (bid($0), $1.use.all, $0.id.id) < (bid($1), $0.use.all, $1.id.id) }
    }
    /// Memory is short: the lowest bidder is asked for less, and held if it doesn't come down. Then the next.
    private func giveWay(_ now: Int) {
        for p in order() {
            if let by = p.asked {
                let target = p.run.reduce(0) { $0 + $1.c.leastMB }
                if p.use.all <= target + Self.noise { continue }             // it did what was asked, so the next one is asked too
                if now >= by { hold(p, .emergency, now) }; return
            }
            p.asked = now + Self.answerWithin; let was = p.claimed
            for t in p.run { t.before = t.c.mb; t.c.mb = t.c.leastMB; t.told = (t.c.mb, now + Self.answerWithin); t.cut = now }
            decide(p.run.isEmpty ? "Memory is short. \(p.id.name) was asked to stop, because it never claimed what it's using." : p.claimed < was ? "Memory is short. \(p.id.name) was asked to go from \(Words.gb(was)) to \(Words.gb(p.claimed))." : "Memory is short. \(p.id.name) was asked to use less."); return
        }
    }
    /// The emergency itself. Waits for nobody: whoever is next gives way now, asked or not. `everyone` takes all of them at once.
    public func emergency(_ now: Int, everyone: Bool = false) -> [UInt64] {
        guard sharing else { return [] }; last = max(last, now); let o = order(), take = everyone ? o : Array(o.prefix(1))
        for p in take { for t in p.run { t.c.mb = t.c.leastMB; t.told = (t.c.mb, now) }; p.hold = Hold(by: .emergency, since: now); p.emergencies.append(now) }
        dirty = true; return take.map(\.id.id)
    }

    private func keepMinutes(_ now: Int) {
        for p in parties.values where !p.run.isEmpty || !p.findings.isEmpty {
            guard var m = p.minute else { p.minute = p.seen; continue }
            for s in rubric.signals { if let a = m[s.measure], let b = p.seen[s.measure] { m[s.measure] = max(a, b) } else { m[s.measure] = nil } }; p.minute = m
        }
        guard now - minuteAt >= 60 else { return }; minuteAt = now; let t = Int(date().timeIntervalSince1970)
        for p in parties.values { if let m = p.minute { minutes.append(Minute(t: t, agent: p.id.name, seen: m)); p.minute = nil } }
    }

    // MARK: the person's last word

    public func act(_ a: AgentAct, on id: UInt32, now: Int) {
        guard let (p, t) = find(id) else { return }; last = max(last, now)
        switch a {
        case .first: let on = !t.c.first; for q in parties.values { for u in q.turns { u.c.first = on && u === t } }; decide(on ? "You put \(p.id.name) first." : "\(p.id.name) takes its turn like the rest again.")
        case .less:
            guard t.running else { return }; t.before = t.c.mb; t.c.mb = max(1, t.c.mb / 2); t.c.leastMB = min(t.c.leastMB, t.c.mb); t.cut = now; t.wanted = t.c.mb; t.told = (t.c.mb, now + Self.answerWithin); decide("You asked \(p.id.name) to go from \(Words.gb(t.before)) to \(Words.gb(t.c.mb)).")
        case .hold: if p.hold?.frozen == true { p.hold!.by = .person } else { hold(p, .person, now) }
        case .neverBid: if neverBid.remove(p.id.name) == nil { neverBid.insert(p.id.name); decide("\(p.id.name) can’t bid any more. It still gets its turn by waiting.") } else { decide("\(p.id.name) can bid again.") }
        }
        turns(now); dirty = true
    }
    /// The person let it go. For ten minutes, what they let go of isn't held again for the same reason.
    public func resumed(_ key: UInt64, now: Int) {
        guard let p = parties[key], let h = p.hold else { return }; last = max(last, now); p.hold = nil; for t in p.turns { t.renewed = now; t.told = nil }
        for f in p.findings where f.step == .hold { p.excused[f.signal] = now + 600 }; if case .signal(let s) = h.by { p.excused[s] = now + 600 }
        p.emergencies = []; decide("You let \(p.id.name) carry on."); turns(now); dirty = true
    }
    /// What was frozen has ended or was quit, so there is nothing left to hold.
    public func ended(_ key: UInt64) { if let p = parties[key], let h = p.hold, h.by != .rules { p.hold = nil; dirty = true } }
    public func note(_ s: String) { decide(s) }
    /// What was decided before this start.
    public func recall(_ d: [AgentDecision]) { decisions = Array((decisions + d.sorted { $0.date > $1.date }).prefix(200)) }
    public func owner(of id: UInt32) -> UInt64? { find(id)?.0.id.id }
    public func hold(of key: UInt64) -> By? { parties[key]?.hold?.by }
    /// A judgement for the record that the next rubric is tried on.
    public func judged(_ id: String, worth: Bool) -> Minute? {
        guard let m = worst[id] else { return nil }; worst[id]!.worth = worth; dirty = true; return Minute(t: Int(date().timeIntervalSince1970), agent: m.f.agent, seen: m.seen, harm: worth)
    }
    public func stop() { for k in parties.keys { deeds.append(.letGo(k)); deeds.append(.returnApps(k)) }; parties = [:]; worst = [:]; dirty = true }

    // MARK: in words

    private func title(_ f: Finding, _ n: String) -> String {
        if f.measured == nil { return "\(n) can’t be measured" }
        switch f.signal {
        case "over": return "\(n) used more than it claimed"
        case "unclaimed": return "\(n) is doing heavy work it never claimed"
        case "loose": return "\(n) started a helper on its own"
        case "late": return "\(n) stopped answering"
        case "retries": return "\(n) keeps asking after a no"
        case "pieces": return "\(n) split one job into many"
        case "undone": return "\(n) tried to pause what you resumed"
        case "rules": return "TheGuard’s rules were changed from outside"
        default: return "\(n): " + (rubric.signals.first { $0.id == f.signal }?.asks ?? f.signal)
        }
    }
    private func told(_ f: Finding, _ p: Party, you: Bool = true) -> String {
        let y = you ? "You" : "It", x = f.measured ?? 0
        switch f.signal {
        case "over": return "\(y) used \(Words.gb(p.used)) of the \(Words.gb(p.claimed)) \(you ? "you" : "it") claimed."
        case "unclaimed": return "\(y) used \(Words.gb(Int(x * 1024))) without a claim."
        case "loose": return "A helper \(you ? "you" : "it") started left \(you ? "your" : "its") family and uses \(Words.gb(Int(x * 1024)))."
        case "late": return "\(y) didn't answer for \(Int(x)) seconds."
        case "retries": return "\(y) asked \(Int(x)) more times after a no."
        case "pieces": return "\(y) claimed \(Int(x)) jobs in ten minutes."
        case "undone": return "\(y) tried to pause again what the person had resumed."
        default: return title(f, p.id.name) + "."
        }
    }
    static func why(_ b: By, _ p: Party, _ a: Agents) -> String {
        switch b {
        case .person: return "You asked for it.".replacingOccurrences(of: "You", with: "The person")
        case .emergency: return "Memory ran short."
        case .rules: return "TheGuard’s own rules were changed from outside."
        case .room: return "Other apps need the memory."
        case .signal(let s): return p.findings.first { $0.signal == s }.map { a.told($0, p, you: false) } ?? "It went past a limit."
        }
    }
    private func about(_ s: Int) -> String { Words.duration(s) }
    private func because(_ p: Party, _ t: Turn) -> String {
        if let h = p.hold { return h.by == .person ? "Held by you. Right-click to let it go." : "On hold. " + Self.why(h.by, p, self) }
        if t.running {
            let b = inside(p), left = t.ends - last, box = b > 0 ? " Containers it started hold \(Words.gb(b))." : ""; if let d = t.told { return "It was asked to go down to \(Words.gb(d.mb))." + (left > 0 ? " It has \(about(left)) left." : "") + box }
            return (left > 0 ? "It has \(about(left)) left." : "It has taken longer than it said.") + box
        }
        if let b = blocked(p, t) { return b }
        if world?.short == true { return "Memory is short, so nothing new starts." }
        let s = t.about > 0 ? " It starts in \(about(t.about))" : "", b = t.behind.flatMap(find)
        if let b { return "It needs \(t.c.uses.first { b.1.c.uses.contains($0) } ?? "a tool"), which \(b.0.id.name) is using." + (s.isEmpty ? "" : s + ", when \(b.0.id.name) finishes.") }
        return "It needs \(Words.gb(t.c.mb)), and \(Words.gb(spareMB)) is free now." + (s.isEmpty ? " Other apps have to finish first." : s + ".")
    }

    /// What the console shows.
    /// Everything noticed about someone today, and not only what there is room to show.
    public func noticed(_ agent: String) -> [Finding] { worst.values.map(\.f).filter { $0.agent == agent && $0.step > .note } }
    public func state(week: Trial = Trial()) -> AgentsState {
        var s = AgentsState(); s.sharing = sharing; s.keptFreeMB = floorMB; s.roomMB = spareMB; s.decisions = decisions; s.rubric = rubric; s.week = week; s.byBid = byBid
        guard sharing else { return s }
        s.turns = parties.values.flatMap { p in p.turns.map { t -> AgentTurn in
            var a = AgentTurn(id: t.c.id, agent: p.id.name, why: t.why, mb: t.c.mb, state: p.hold != nil ? .held : t.running ? .running : .waiting, startsIn: t.running ? 0 : t.about, lasts: t.running ? max(0, t.ends - last) : t.c.secs, bid: t.c.bid, because: because(p, t))
            a.behind = t.behind.flatMap(find)?.0.id.name; a.tools = t.c.uses; a.first = t.c.first; a.mayBid = !neverBid.contains(p.id.name); a.load = p.family?.load; a.seat = p.id.id; a.paid = t.running ? t.price : 0; a.waited = t.running ? 0 : max(0, last - t.c.asked); return a
        } }.sorted { a, b in let o: [AgentTurn.State] = [.running, .held, .waiting], x = o.firstIndex(of: a.state)!, y = o.firstIndex(of: b.state)!; return x != y ? x < y : a.startsIn != b.startsIn ? a.startsIn < b.startsIn : a.id < b.id }
        s.seats = parties.values.sorted { $0.id.id < $1.id.id }.map { AgentSeat(id: $0.id.id, agent: $0.id.name, points: max(0, Self.pointsAnHour - $0.spent(last)), mayBid: !neverBid.contains($0.id.name)) }
        var pairs: [String: SharedFiles] = [:]
        for p in parties.values { for at in p.places { for (_, name, paths) in shared(at, p) {
            let who = [p.id.name, name].sorted(), k = who.joined(separator: "\0"); pairs[k] = SharedFiles(agents: who, paths: Array(Set((pairs[k]?.paths ?? []) + paths)).sorted())
        } } }
        s.overlaps = pairs.values.sorted { $0.id < $1.id }
        // What the person has already judged makes room for what they haven't.
        // Trouble that is still going on comes before trouble that is over, and both before what the person has already judged.
        let open = worst.values.filter { $0.worth == nil }, more = max(0, Rubric.shortlist(open.map(\.f), .max).shown.count - rubric.show_at_most); var shown: [Finding] = []
        for part in [open.filter(\.live), open.filter { !$0.live }, worst.values.filter { $0.worth != nil }] { shown += Rubric.shortlist(part.map(\.f), max(0, rubric.show_at_most - shown.count)).shown }
        s.more = more; s.settled = small
        s.signals = shown.compactMap { f in let k = f.agent + "\u{0}" + f.signal; guard let m = worst[k] else { return nil }
            var n = SignalNote(id: k, agent: f.agent, signal: f.signal, title: f.signal == "rules" ? decisionsTitle : title(f, f.agent), outcome: m.outcome, step: f.step, date: m.date, measured: f.measured, claimedMB: m.claimed, usedMB: m.used, says: m.says); n.worth = m.worth; return n }
        return s
    }
    private var decisionsTitle: String { changed == [.settings] || changed.isEmpty ? "TheGuard’s settings were changed from outside" : "TheGuard’s rules were changed from outside" }
}
