import CoreGraphics
import Foundation

/// What the console shows: all the memory as 256 lines, any recorded moment, and what each part of it can do. No drawing here, so every rule can be tested.
public struct Bundle256: Identifiable, Equatable, Sendable {
    public static let lines = 256, others = "Everything else"
    public var id: String { name }
    public var name: String, mb: Int, at: Int, count: Int, isRest = false       // lines `at` to `at + count`

    /// Apps at true scale, biggest first, then whatever is left. Compressed memory can make apps add up to more than is really in use; then they share what is.
    public static func group(_ apps: [(name: String, mb: Int)], usedMB: Int, totalMB: Int, most: Int = 10) -> [Bundle256] {
        let total = Double(max(1, totalMB)), used = min(total, Double(max(0, usedMB))), lit = Int((used / total * Double(lines)).rounded())
        let top = apps.filter { $0.mb > 0 }.sorted { ($0.mb, $1.name) > ($1.mb, $0.name) }.prefix(most), sum = Double(top.reduce(0) { $0 + $1.mb }), k = sum > used ? used / sum : 1
        var out: [Bundle256] = [], at = 0, so = 0.0
        for a in top where at < lit {
            so += Double(a.mb) * k; let end = min(lit, max(at + 1, Int((so / total * Double(lines)).rounded())))
            out.append(Bundle256(name: a.name, mb: a.mb, at: at, count: end - at)); at = end
        }
        if at < lit, used > sum { out.append(Bundle256(name: others, mb: Int(used - sum), at: at, count: lit - at, isRest: true)) }
        else if at < lit, !out.isEmpty { out[out.count - 1].count += lit - at }
        return out
    }
    /// "17 lines hold 4.2 GB of memory"
    public var words: String { "\(count) \(count == 1 ? "line holds" : "lines hold") \(Words.size(UInt64(mb) << 20)) of memory" }
}

/// Where everything in the top half goes. The number sits under the free lines while there's room, and below the lines when there isn't.
public struct HarpPlan: Equatable, Sendable {
    public var crowded: Bool, most: Int, left = 26.0, pitch: Double, ends: [Double], lowest: Double, freeEnd: Double
    public var labels: [CGPoint], pushed: [Bool], number: CGRect, font: Double, senses: CGRect
    public static let labelHeight = 22.0

    public static func rows(_ size: CGSize, crowded: Bool) -> Int { crowded ? min(10, max(3, Int((size.height - 136 - 40) / 19))) : 10 }
    public init(_ size: CGSize, _ b: [Bundle256], crowded: Bool, width: (Bundle256) -> Double) {
        let w = size.width, h = size.height; self.crowded = crowded; most = Self.rows(size, crowded: crowded); pitch = (w - 48) / Double(Bundle256.lines)
        let zone = crowded ? h - 136 : h - 28, step = crowded ? min(26, (zone - 40) / Double(most)) : min(29, (zone - 90) / 10)
        ends = b.indices.map { zone - Double($0) * step }; lowest = zone
        freeEnd = crowded ? max(10, min(50, zone - Double(most) * step - 22)) : 58
        var l: [CGPoint] = [], p: [Bool] = []
        for (i, x) in b.enumerated() { let end = left + Double(x.at + x.count) * pitch + 5, room = w - 16 - width(x), out = end > room; l.append(CGPoint(x: min(end, room), y: ends[i] - 18)); p.append(out) }
        labels = l; pushed = p
        font = crowded ? min(92, h * 0.24) : min(104, h * 0.255)
        if crowded { number = CGRect(x: 24, y: h - 130, width: 340, height: font + 24); senses = CGRect(x: 376, y: h - 84, width: w - 392, height: 34) }
        else { let x = w * 0.463; number = CGRect(x: x, y: h * 0.407, width: 360, height: font + 28); senses = CGRect(x: x, y: h - 62, width: w - x - 20, height: 34) }
    }
    /// Whether the roomy arrangement works: no line or name runs into the number.
    public static func fits(_ size: CGSize, _ b: [Bundle256], width: (Bundle256) -> Double) -> Bool {
        let p = HarpPlan(size, b, crowded: false, width: width); guard !p.pushed.contains(true) else { return false }
        return !b.indices.contains { i in p.ends[i] > p.number.minY - 8 && p.labels[i].x + width(b[i]) > p.number.minX - 10 }
    }
    /// The bundle under a point, by its lines or its name.
    public func hit(_ q: CGPoint, _ b: [Bundle256], width: (Bundle256) -> Double) -> Bundle256? {
        if let i = b.indices.first(where: { CGRect(x: labels[$0].x, y: labels[$0].y, width: width(b[$0]), height: Self.labelHeight).contains(q) }) { return b[i] }
        let n = Int(((q.x - left) / pitch + 0.5).rounded(.down)); return b.indices.first { n >= b[$0].at && n < b[$0].at + b[$0].count && q.y >= 0 && q.y < ends[$0] + 6 }.map { b[$0] }
    }
}

/// One recorded moment.
public struct Moment: Equatable, Sendable {
    public var date: Date, cpu: Int, gpu: Int, usedMB: Int, totalMB: Int, apps: [String: Int]
    public var memory: Int { min(100, Int((Double(usedMB) / Double(max(1, totalMB)) * 100).rounded())) }
    public func bundles(_ most: Int = 10) -> [Bundle256] { Bundle256.group(apps.map { ($0.key, $0.value) }, usedMB: usedMB, totalMB: totalMB, most: most) }

    /// What was running at `t`. `named` are the readings that name apps, in order. Nil when nothing was recorded near it: the computer was asleep or off.
    public static func at(_ t: Date, _ named: [Sample], totalMB: Int, within: Double = 150) -> Moment? {
        var lo = 0, hi = named.count; let x = t.timeIntervalSince1970
        while lo < hi { let m = (lo + hi) / 2; if Double(named[m].t) <= x { lo = m + 1 } else { hi = m } }       // the first one after it
        guard let s = [lo - 1, lo].filter({ named.indices.contains($0) }).map({ named[$0] }).min(by: { abs(Double($0.t) - x) < abs(Double($1.t) - x) }), abs(Double(s.t) - x) <= within else { return nil }
        return Moment(date: t, cpu: s.c, gpu: s.g, usedMB: s.u ?? s.m * totalMB / 100, totalMB: totalMB, apps: s.a ?? [:])
    }
    /// "8:01 AM", "Sat 8:01 AM" on another day, or "Dec 22, 8:01 AM" once the name of the day could mean two of them.
    public static func clock(_ d: Date, now: Date = Date()) -> String {
        let c = Calendar.current; if let n = c.dateComponents([.day], from: c.startOfDay(for: d), to: c.startOfDay(for: now)).day, n > 6 { return d.formatted(.dateTime.month(.abbreviated).day().hour().minute()) }
        return d.formatted(Calendar.current.isDate(d, inSameDayAs: now) ? .dateTime.hour().minute() : .dateTime.weekday(.abbreviated).hour().minute())
    }
    public var text: String {
        "\(Moment.clock(date)): CPU \(cpu)%, GPU \(gpu)%, memory \(memory)%." + (apps.isEmpty ? "" : " Biggest: " + apps.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { "\($0.key) \(Words.size(UInt64($0.value) << 20))" }.joined(separator: ", ") + ".")
    }
    /// Plays the whole period in about ten seconds. Where it has got to, 0 to 1, or nil once it has finished.
    public static let replaySeconds = 10.0
    public static func replay(from: Double, after s: Double) -> Double? { let p = from + s / replaySeconds; return p < 1 ? p : nil }

    /// At most `n` points at even times, each the highest in its slice, so a spike is never hidden.
    public static func thin(_ all: [Sample], from: Date, to: Date, n: Int = 240) -> [Sample] {
        let w = max(1, to.timeIntervalSince(from) / Double(n)); var out: [Sample] = [], slot = -1
        for s in all where s.e == nil {
            let k = Int(s.date.timeIntervalSince(from) / w)
            if k != slot { out.append(s); slot = k } else { let i = out.count - 1; out[i].m = max(out[i].m, s.m); out[i].p = max(out[i].p, s.p); out[i].c = max(out[i].c, s.c); out[i].g = max(out[i].g, s.g); out[i].u = s.u.map { max($0, out[i].u ?? 0) } ?? out[i].u }
        }
        return out
    }
}

/// Crashes close together on the record share a mark.
public struct CrashMark: Identifiable, Equatable, Sendable {
    public var id: String { group }
    public var date: Date, count: Int, name: String, isMac: Bool, group: DiagnosticGroup.ID, sudden = false
    public var words: String { (sudden ? "Your Mac restarted without warning" : isMac ? "Your Mac crashed" : count > 1 ? "\(count) app crashes" : "\(name) crashed") + ", " + Moment.clock(date) }
    public static func on(_ all: [(Diagnostic, Date)], _ range: ClosedRange<Date>, apart: Double) -> [CrashMark] {
        var out: [CrashMark] = []
        for (d, t) in all.filter({ $0.0.kind.crashed && range.contains($0.1) }).sorted(by: { $0.1 < $1.1 }) {
            let g = DiagnosticGroup(all: [d]).id
            if let l = out.last, t.timeIntervalSince(l.date) < apart {
                out[out.count - 1].count += 1; if d.kind == .macCrash || !l.isMac || (d.kind.wholeMac && l.sudden) { out[out.count - 1].name = d.name; out[out.count - 1].group = g; out[out.count - 1].isMac = d.kind.wholeMac; out[out.count - 1].sudden = d.kind == .suddenRestart }
            } else { out.append(CrashMark(date: t, count: 1, name: d.name, isMac: d.kind.wholeMac, group: g, sudden: d.kind == .suddenRestart)) }
        }
        return out
    }
}

/// One thing a right-click offers. The same list is given to VoiceOver, so nothing needs a mouse.
public struct ConsoleAct: Identifiable, Equatable, Sendable {
    public enum Verb: String, Sendable { case pause, resume, ask, finder, protect, allow, quit, go, replay, copy }
    /// Its place in the action table. A report's copy is the whole report.
    public func deed(in p: ActionRow.Part) -> Deed { switch verb { case .pause, .resume: return .pause; case .ask: return .ask; case .finder: return .reveal; case .protect, .allow: return .neverPause; case .quit: return .quit; case .go: return .goHere; case .replay: return .replay; case .copy: return p == .report ? .copyReport : .copy } }
    public var id: String { title }
    public var title: String, verb: Verb, why = "", off = false, danger = false, gap = false       // why: why it can't be used now
}
extension AppLoad {
    /// Only ordinary apps, which can offer to save. Protected ones too: that is about pausing, and quitting is the person's own choice, asked twice. Never part of macOS, and never this one.
    public var canQuit: Bool { name != "TheGuard" && bundlePath.map { !$0.hasPrefix("/System/Library/") && $0.hasSuffix(".app") } == true }
}
public enum ConsoleMenu {
    /// A bundle in the console. Nothing can be paused or quit from the past, because the picture isn't of now.
    public static func bundle(_ a: AppLoad?, agent: String?, past: Bool, shielded: Bool = false) -> [ConsoleAct] {
        let held = a?.paused == true, can = !past && (held || a?.can_pause == true), why = past ? "In the past" : can ? "" : "Protected"
        return [ConsoleAct(title: Deed.pause(held: held), verb: held ? .resume : .pause, why: why, off: !can)]
            + (agent.map { [ConsoleAct(title: Deed.ask($0), verb: .ask, gap: true)] } ?? [])
            + [ConsoleAct(title: Deed.reveal.title, verb: .finder, off: a?.bundlePath == nil, gap: agent == nil),
               shielded ? ConsoleAct(title: Deed.neverPause(kept: true), verb: .allow, off: past, gap: true) : ConsoleAct(title: Deed.neverPause(kept: false), verb: .protect, why: why, off: !can, gap: true),
               ConsoleAct(title: Deed.quitIt, verb: .quit, why: past ? "In the past" : "", off: past || !(held || a?.canQuit == true), danger: true)]
    }
    public static func record(_ t: String, agent: String?) -> [ConsoleAct] {
        [ConsoleAct(title: "Go to \(t)", verb: .go), ConsoleAct(title: Deed.replay.title, verb: .replay)]
            + (agent == nil ? [] : [ConsoleAct(title: Deed.ask.title + " what happened here", verb: .ask, gap: true)]) + [ConsoleAct(title: Deed.copy.title + " this moment", verb: .copy, gap: agent == nil)]
    }
    public static func report(agent: String?) -> [ConsoleAct] {
        (agent.map { [ConsoleAct(title: "\(Deed.ask.title) \($0)", verb: .ask)] } ?? []) + [ConsoleAct(title: Deed.reveal.title, verb: .finder), ConsoleAct(title: Deed.copyReport.title, verb: .copy, gap: true)]
    }
}
