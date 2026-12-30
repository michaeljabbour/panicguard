import Foundation

/// The latest state of one session, as the adapters in `integrations/` wrote it. Any program of this person's can write that file, so nothing in it is taken on trust.
public struct SessionRow: Decodable, Sendable {
    var id, source, state: String, seen: Double, model, folder: String?, pid, pid_seen, tokens, used, window, percent, bytes: Double?
    enum CodingKeys: String, CodingKey { case id, source, state, seen, model, folder, pid, pid_seen, tokens, used, window, percent, bytes }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func n(_ k: CodingKeys) -> Double? { (try? c.decode(Double.self, forKey: k)).flatMap { (0...1e16).contains($0) ? $0 : nil } }
        id = (try? c.decode(String.self, forKey: .id)) ?? ""; source = (try? c.decode(String.self, forKey: .source)) ?? ""; state = (try? c.decode(String.self, forKey: .state)) ?? ""; seen = n(.seen) ?? -1
        model = try? c.decode(String.self, forKey: .model); folder = Insight.folder(try? c.decode(String.self, forKey: .folder)); pid = n(.pid); pid_seen = n(.pid_seen); tokens = n(.tokens); used = n(.used); window = n(.window); percent = n(.percent); bytes = n(.bytes)
    }
    public static func read(_ file: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".theguard-health/health.json")) -> [SessionRow] {
        guard let v = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]), v.isRegularFile == true, v.isSymbolicLink == false, (v.fileSize ?? .max) <= 262_144,
              let d = try? Data(contentsOf: file), let r = try? JSONDecoder().decode([SessionRow].self, from: d) else { return [] }
        return Array(r.prefix(128))
    }
}

/// One session at one moment. Short keys, because there is one of these for every session every minute.
public struct SessionNote: Codable, Equatable, Identifiable, Sendable {
    public var id: String { i }
    public var i: String                   // the shortened hash the adapter made of the session's own id
    public var s: String, e: String        // which client, and what it last reported
    public var q = 0                       // seconds since that report
    public var n: String?                  // the model, for a local runtime
    public var f: String?                  // the name of the folder it works in, never where that is
    public var k: Int?, u: Int?, w: Int?, c: Int?      // tokens so far, tokens in the context, the size of the context, and how full it is in percent
    public var mb: Int?                    // memory of its program and everything that started, in MB. Missing when it can't be told
    public var o: Int?                     // how many other sessions run in that same program, and so share that memory
    public init(i: String, s: String, e: String, q: Int = 0, n: String? = nil, k: Int? = nil, u: Int? = nil, w: Int? = nil, c: Int? = nil, mb: Int? = nil, o: Int? = nil, f: String? = nil) { self.i = i; self.s = s; self.e = e; self.q = q; self.n = n; self.k = k; self.u = u; self.w = w; self.c = c; self.mb = mb; self.o = o; self.f = f }

    public static let most = 40            // more than anyone runs at once. The most recent are kept
    static let runtimes: Set<String> = ["Ollama", "llama.cpp"], sources: Set<String> = ["Claude", "Codex", "Amplifier", "Generic", "Ollama", "llama.cpp"], over: Set<String> = ["closed", "online", "empty", "unavailable", "unloaded"]
    private static func plain(_ s: String, _ ok: (UInt8) -> Bool) -> Bool { !s.isEmpty && s.utf8.count <= 16 && s.utf8.allSatisfy(ok) }

    /// The sessions still there at `now`.
    public static func from(_ rows: [SessionRow], _ table: ProcessTable, now: Int) -> [SessionNote] {
        var live: [(seen: Int, pid: Int32?, note: SessionNote)] = []
        for r in rows {
            guard sources.contains(r.source), !over.contains(r.state), r.seen >= 0, r.seen <= Double(now + 60),
                  plain(r.id, { (48...57).contains($0) || (97...102).contains($0) }), plain(r.state, { (97...122).contains($0) }) else { continue }
            let seen = Int(r.seen), quiet = max(0, now - seen), local = runtimes.contains(r.source)
            // The program it reported from is still that one only if it had started by then: numbers are used again.
            let pid = r.pid.flatMap { Int32(exactly: $0) }.flatMap { p -> Int32? in guard p > 1, table[p]?.began(by: min(seen, r.pid_seen.map { Int($0) } ?? seen)) == true else { return nil }; return p }
            if pid == nil, quiet > (local ? 45 : 900) { continue }
            let used = r.used.map { Int($0) }, window = r.window.flatMap { $0 >= 1 ? Int($0) : nil }
            var full = r.percent; if full == nil, let u = r.used, let w = window { full = u / Double(w) * 100 }
            let kept = (r.model ?? "").unicodeScalars.filter { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "_.:/-".unicodeScalars.contains($0)) }.prefix(64), model = String(String.UnicodeScalarView(kept))
            live.append((seen, pid, SessionNote(i: r.id, s: r.source, e: r.state, q: quiet, n: model.isEmpty ? nil : model, k: r.tokens.map { Int($0) }, u: used, w: window, c: full.map { Int(min(100, $0)) }, mb: local ? r.bytes.map { Int($0) >> 20 } : nil, f: r.folder)))
        }
        live = Array(live.sorted { ($0.seen, $1.note.i) > ($1.seen, $0.note.i) }.prefix(most))
        let pids = live.compactMap(\.pid), with = Dictionary(pids.map { ($0, 1) }, uniquingKeysWith: +), sizes = measure(Set(pids), table)
        return live.map { x in var n = x.note; if let p = x.pid { n.mb = sizes[p].map { Int($0 >> 20) }; let more = (with[p] ?? 1) - 1; n.o = more > 0 ? more : nil }; return n }
    }
    /// Each program with everything it started. A session started by another counts for itself, and not for that one too.
    static func measure(_ roots: Set<Int32>, _ table: ProcessTable) -> [Int32: UInt64] {
        var out: [Int32: UInt64] = [:]; guard !roots.isEmpty else { return out }
        for p in table.values {
            var at = p, n = 0
            while n < 64 {
                if roots.contains(at.pid) { out[at.pid, default: 0] += p.memory; break }
                guard let up = table[at.ppid], up.pid != at.pid, up.start <= at.start || at.start == 0 else { break }
                at = up; n += 1
            }
        }
        return out
    }

    // MARK: in words

    public var name: String { f.map { "\($0) · \(s)" } ?? "\(s) · \(n ?? String(i.prefix(6)))" }
    public var state: String {
        let known = ["tool": "Running a tool", "approval": "Waiting for approval", "denied": "Approval denied", "limited": "Rate limited", "failure": "Something failed", "retry": "Retrying", "done": "Finished its turn", "loaded": "Model in memory", "unknown": "Usage reported", "working": "Working", "ready": "Ready", "serving": "Serving"], w = known[e] ?? e
        return q < 120 || Self.runtimes.contains(s) ? w : q < 7200 ? "\(w), last heard \(q / 60) min before" : "\(w), last heard \(q / 3600) h before"
    }
    public var tokens: String {
        var v: [String] = []
        if let u { v.append("Context \(Self.short(u))" + (w.map { " of \(Self.short($0))" } ?? "") + " tokens") }
        if let c { v.append(v.isEmpty ? "Context \(c)% full" : "\(c)% full") }
        if let k { v.append("\(Self.short(k)) \(s == "Claude" ? "input " : "")tokens so far") }
        return v.isEmpty ? "Tokens not reported" : v.joined(separator: ", ")
    }
    public var memory: String { mb.map { Words.size(UInt64($0) << 20) } ?? "Memory unknown" }
    public var shared: String { o.map { "shared with \($0) more" } ?? "" }
    /// 950, 130K, 2.1M
    public static func short(_ n: Int) -> String { n < 1000 ? "\(n)" : n < 999_500 ? "\(Int((Double(n) / 1000).rounded()))K" : String(format: "%.1fM", Double(n) / 1_000_000) }
}

/// How far one subscription limit was used at one moment.
public struct LimitNote: Codable, Equatable, Identifiable, Sendable {
    public var id: String { "\(s)/\(m ?? 0)" }
    public var s: String                   // whose it is, such as "Claude" or "Codex · work"
    public var m: Int?                     // how many minutes it runs. Missing when the provider didn't say
    public var u: Int                      // percent used, rounded down, so 100 means that nothing was left
    public var r: Int?                     // when it starts again
    public init(s: String, m: Int? = nil, u: Int, r: Int? = nil) { self.s = s; self.m = m; self.u = u; self.r = r }
    public static func from(_ all: [PlanLimit]) -> [LimitNote] { all.prefix(12).map { LimitNote(s: $0.source, m: $0.minutes == 0 ? nil : $0.minutes, u: Int(min(100, max(0, $0.used))), r: $0.resets) } }
    public var title: String { "\(s) · \(PlanLimit.term(m ?? 0))" }
    fileprivate func same(_ o: LimitNote) -> Bool { s == o.s && m == o.m && u == o.u && abs((r ?? 0) - (o.r ?? 0)) <= 600 }
    /// Whether to write them now: when one has changed, and otherwise every ten minutes.
    static func due(_ last: (t: Int, l: [LimitNote]), _ t: Int, _ now: [LimitNote]) -> Bool { !now.isEmpty && (t - last.t >= 600 || last.l.count != now.count || !zip(last.l, now).allSatisfy { $0.same($1) }) }
}

/// Every session at one moment. An empty list says that the last of them had gone.
public struct SessionMoment: Codable, Equatable, Sendable {
    public var t: Int, x: [SessionNote]
    /// The subscription limits, when one of them changed or ten minutes have passed.
    public var l: [LimitNote]?
    public init(t: Int, x: [SessionNote], l: [LimitNote]? = nil) { self.t = t; self.x = x; self.l = l }
    /// The limits as last written at or before `d`. Empty when nothing was written for eleven minutes. One that had started again by then is left out.
    public static func limits(at d: Date, _ all: [SessionMoment]) -> [LimitNote] {
        let t = Int(d.timeIntervalSince1970)
        for m in all.reversed() where m.t <= t { if t - m.t > 660 { break }; if let l = m.l, !l.isEmpty { return l.filter { $0.r.map { $0 > t } ?? true } } }
        return []
    }
    /// The last look at or before `d`. Empty when nobody looked within two and a half minutes: no session was reporting, or TheGuard wasn't running.
    public static func at(_ d: Date, _ all: [SessionMoment]) -> [SessionNote] {
        let t = Int(d.timeIntervalSince1970); var lo = 0, hi = all.count
        while lo < hi { let m = (lo + hi) / 2; if all[m].t <= t { lo = m + 1 } else { hi = m } }
        return lo > 0 && t - all[lo - 1].t <= 150 ? all[lo - 1].x : []
    }
}

/// What each agent session was doing, written beside the flight record, so a slowdown can be matched to it days later. No prompts, full paths or arguments.
public final class SessionRecord: @unchecked Sendable {      // safe from any thread
    private let ledger: Ledger, lock = NSLock()
    private var had = true                 // some were reporting at the last look
    private var limits: (t: Int, l: [LimitNote]) = (0, [])       // as last written, and when
    public convenience init(folder: URL) { self.init(folder: folder, limit: Keep.sessionsMB << 20) }
    init(folder: URL, limit: Int) { ledger = Ledger(file: folder.appendingPathComponent("sessions.jsonl"), limit: limit) }
    /// Nothing is written while there are none, except once, when the last has gone.
    public func add(_ m: SessionMoment) {
        var m = m; lock.lock(); let write = had || !m.x.isEmpty; had = !m.x.isEmpty
        if write, let l = m.l { if LimitNote.due(limits, m.t, l) { limits = (m.t, l) } else { m.l = nil } }
        lock.unlock(); if write { ledger.add(m) }
    }
    public func read(since: Date) -> [SessionMoment] { let t = Int(since.timeIntervalSince1970) - 150; return ledger.read(SessionMoment.self, since: since.addingTimeInterval(-150)).filter { $0.t >= t } }
}
